import { execFile } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer, type Server, type Socket } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';

const cli = fileURLToPath(new URL('./daemon.ts', import.meta.url));

describe.skipIf(process.platform === 'win32')('remote-pi-daemon POSIX CLI', () => {
  let directory: string;
  let socketPath: string;
  let server: Server;
  let requests: unknown[];
  let respond: (socket: Socket) => void;

  function runCli(args: string[], path = socketPath) {
    return new Promise<{ code: number; stdout: string; stderr: string }>((resolve, reject) => {
      execFile(process.execPath, ['--import', 'tsx', cli, ...args], {
        env: { ...process.env, REMOTE_PI_SUPERVISOR_SOCK: path },
        timeout: 4_000,
        maxBuffer: 4 * 1024 * 1024,
      }, (error, stdout, stderr) => {
        if (error && typeof error.code !== 'number') reject(error);
        else resolve({ code: error?.code ?? 0, stdout, stderr });
      });
    });
  }

  beforeEach(async () => {
    directory = await mkdtemp(join(tmpdir(), 'rp-daemon-'));
    socketPath = join(directory, 'test.sock');
    requests = [];
    respond = (socket) => socket.end();
    server = createServer((socket) => {
      socket.on('error', () => socket.destroy());
      socket.setEncoding('utf8');
      let request = '';
      socket.on('data', (chunk: string) => {
        request += chunk;
        const newline = request.indexOf('\n');
        if (newline === -1) return;
        requests.push(JSON.parse(request.slice(0, newline)));
        request = request.slice(newline + 1);
        respond(socket);
      });
    });
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject).listen(socketPath, resolve);
    });
  });

  afterEach(async () => {
    await new Promise<void>((resolve) => server.close(() => resolve()));
    await rm(directory, { recursive: true, force: true });
  });

  it('prints a success reply on stdout and exits 0', async () => {
    const reply = { ok: true, data: { daemons: [{ id: 'test-daemon' }] } };
    respond = (socket) => socket.end(JSON.stringify(reply) + '\n');

    const result = await runCli(['status']);
    expect(result).toMatchObject({ code: 0, stderr: '' });
    expect(JSON.parse(result.stdout)).toEqual(reply);
    expect(result.stdout.endsWith('\n')).toBe(true);
    expect(requests).toEqual([{ op: 'status' }]);
  });

  it('prints a supervisor rejection on stdout and exits 1', async () => {
    const reply = { ok: false, error: 'no daemon with id missing' };
    respond = (socket) => socket.end(JSON.stringify(reply) + '\n');

    const result = await runCli(['start', 'missing']);
    expect(result).toMatchObject({ code: 1, stderr: '' });
    expect(JSON.parse(result.stdout)).toEqual(reply);
    expect(requests).toEqual([{ op: 'start', id: 'missing' }]);
  });

  it('preserves UTF-8 even across socket chunks', async () => {
    const cwd = '/tmp/你好 🌍';
    const reply = { ok: true, data: { cwd } };
    const frame = Buffer.from(JSON.stringify(reply) + '\n');
    const split = frame.indexOf(Buffer.from('🌍')) + 1;
    respond = (socket) => {
      socket.write(frame.subarray(0, split));
      setTimeout(() => socket.end(frame.subarray(split)), 50);
    };

    const result = await runCli(['register', cwd]);
    expect(result).toMatchObject({ code: 0, stderr: '' });
    expect(JSON.parse(result.stdout)).toEqual(reply);
    expect(requests).toEqual([{ op: 'register', cwd }]);
  });

  it('drains a large JSON reply to piped stdout before exiting', async () => {
    const reply = { ok: true, data: 'x'.repeat(2 * 1024 * 1024) };
    respond = (socket) => socket.end(JSON.stringify(reply) + '\n');

    const result = await runCli(['list']);
    expect(result).toMatchObject({ code: 0, stderr: '' });
    expect(result.stdout.length).toBe(JSON.stringify(reply, null, 2).length + 1);
    expect(JSON.parse(result.stdout)).toEqual(reply);
  });

  it.each(['not JSON\n', '{}\n', '\n'])('rejects an invalid reply (%j) on stderr', async (frame) => {
    respond = (socket) => socket.end(frame);

    const result = await runCli(['status']);
    expect(result).toMatchObject({ code: 1, stdout: '' });
    expect(result.stderr).toContain('malformed supervisor reply');
  });

  it('reports a closed socket without retrying a mutation', async () => {
    respond = (socket) => socket.end('{"ok":');

    const result = await runCli(['restart', 'test-daemon']);
    expect(result).toMatchObject({ code: 1, stdout: '' });
    expect(result.stderr).toContain('closed before a complete reply');
    expect(requests).toEqual([{ op: 'restart', id: 'test-daemon' }]);
  });

  it('reports an unreachable supervisor on stderr', async () => {
    const result = await runCli(['status'], join(directory, 'missing.sock'));
    expect(result).toMatchObject({ code: 1, stdout: '' });
    expect(result.stderr).toContain('cannot reach supervisor');
    expect(requests).toEqual([]);
  });

  it('prints usage on stderr and exits 2 without sending a request', async () => {
    const result = await runCli(['restart']);
    expect(result).toMatchObject({ code: 2, stdout: '' });
    expect(result.stderr).toContain('usage: remote-pi-daemon');
    expect(result.stderr).toContain('restart needs <id>');
    expect(requests).toEqual([]);
  });
});
