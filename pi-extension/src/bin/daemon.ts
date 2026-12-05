#!/usr/bin/env node
/**
 * remote-pi-daemon — manage pi daemons via the supervisor UDS control protocol.
 *
 * Talks JSONL to `~/.pi/remote/supervisor.sock` (the same IPC the extension
 * uses), so it always reflects — and mutates — the running supervisor instead
 * of spawning a second one.
 *
 * Designed for non-interactive callers (Cockpit SSH exec): one request, one
 * JSON reply on stdout, exit code 0 only when `ok:true`.
 *
 *   remote-pi-daemon list
 *   remote-pi-daemon status
 *   remote-pi-daemon start <id> | stop <id> | restart <id>
 *   remote-pi-daemon start_all | stop_all | restart_all
 *   remote-pi-daemon register <cwd> | unregister <id>
 */
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';

const USAGE = `usage: remote-pi-daemon <op> [arg]
ops:
  list | status
  start <id> | stop <id> | restart <id>
  start_all | stop_all | restart_all
  register <cwd> | unregister <id>
socket: \$REMOTE_PI_SUPERVISOR_SOCK (default ~/.pi/remote/supervisor.sock)`;

const REPLY_TIMEOUT_MS = 10_000;

function socketPath(): string {
  return (
    process.env.REMOTE_PI_SUPERVISOR_SOCK ||
    path.join(os.homedir(), '.pi', 'remote', 'supervisor.sock')
  );
}

function buildRequest(argv: string[]): { ok: true; req: Record<string, unknown> } | { ok: false; why: string } {
  const [op, ...rest] = argv;
  switch (op) {
    case 'list':
    case 'status':
    case 'start_all':
    case 'stop_all':
    case 'restart_all':
      return { ok: true, req: { op } };
    case 'start':
    case 'stop':
    case 'restart':
    case 'unregister':
      return rest[0] ? { ok: true, req: { op, id: rest[0] } } : { ok: false, why: op + ' needs <id>' };
    case 'register':
      return rest[0] ? { ok: true, req: { op, cwd: rest[0] } } : { ok: false, why: 'register needs <cwd>' };
    default:
      return { ok: false, why: 'unknown op: ' + (op ?? '(none)') };
  }
}

function requestReply(req: Record<string, unknown>): Promise<{ ok: boolean; data?: unknown; error?: string }> {
  return new Promise((resolve, reject) => {
    const endpoint = socketPath();
    const s = net.connect(endpoint);
    s.setEncoding('utf8');
    let buf = '';
    const finish = (fn: () => void) => {
      clearTimeout(timer);
      s.destroy();
      fn();
    };
    const timer = setTimeout(() => {
      finish(() => reject(new Error('timeout waiting for supervisor reply (' + endpoint + ')')));
    }, REPLY_TIMEOUT_MS);
    s.on('connect', () => s.write(JSON.stringify(req) + '\n'));
    s.on('data', (chunk: string) => {
      buf += chunk;
      const nl = buf.indexOf('\n');
      if (nl === -1) return;
      const line = buf.slice(0, nl).trim();
      try {
        const reply = JSON.parse(line);
        if (typeof reply?.ok !== 'boolean') throw new Error('not a ControlReply');
        finish(() => resolve(reply));
      } catch {
        finish(() => reject(new Error('malformed supervisor reply: ' + line.slice(0, 200))));
      }
    });
    s.on('end', () => {
      finish(() => reject(new Error('supervisor socket closed before a complete reply (' + endpoint + ')')));
    });
    s.on('error', (e: Error) => {
      finish(() => reject(new Error('cannot reach supervisor at ' + endpoint + ': ' + e.message)));
    });
  });
}

async function main(): Promise<number> {
  const built = buildRequest(process.argv.slice(2));
  if (!built.ok) {
    console.error(USAGE);
    console.error('error: ' + built.why);
    return 2;
  }
  try {
    const reply = await requestReply(built.req);
    console.log(JSON.stringify(reply, null, 2));
    return reply.ok ? 0 : 1;
  } catch (e) {
    console.error('error: ' + (e instanceof Error ? e.message : String(e)));
    return 1;
  }
}

// Let Node drain stdout and stderr pipes before exiting (e.g. over SSH).
main().then((code) => { process.exitCode = code; });
