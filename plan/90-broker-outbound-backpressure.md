# Plan 90 — Broker UDS outbound backpressure

**Status:** aceite do usuário confirmado em 2026-11-26; reprodução read-only do Broker real em andamento no Scout Extension (`e33760cf-f279-47bf-a91d-2542a39615e8`). Implementação NÃO iniciada: dispatch ao pane Extension segue bloqueado (`cockpit: no Cockpit client attached to this host`). RED causal e GREEN ainda pendentes; não tratar o Scout como autorização para implementar fora do pane.

## Contexto

Plan/89 fechou o lado Peer, não o outbound do broker local. Esta investigação continua a prioridade aceita de estabilidade/interação/tempestividade; não substitui nem cancela plan/79. Cockpit não é pré-requisito do desenho, mas a raiz continua planning-only e não pode implementar no subprojeto.

**CONFIRMED — fonte atual:**

- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/broker.ts:270,390,429,555,612,633,653`: sete chamadas diretas de `socket.write(...)`; busca no arquivo não encontrou `writableLength` ou espera por `drain`. Cobrem injeção Relay, registro, probe, rota local, ACK, resposta de sistema e fanout.
- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/broker.ts:551-568`: `peer.socket.write(line);` é seguido por `delivered.push(targetName);` e ACK `received`, sem observar retorno booleano. Exceção nesta rota deixa entrega desconhecida, sem inventar ACK negativo.
- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/broker.ts:130,247,269-276`: `export type RemoteInjectStatus = "received" | "denied";` e `injectFromRemote(env: Envelope): RemoteInjectStatus`. A injeção remota escreve diretamente; a exceção retorna `denied`, e retorno normal publica `received` em audit/callback.
- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/broker_remote.ts:593-606`: `const status = this.broker.injectFromRemote(normalized);` alimenta diretamente `AckBody.status` (exceto quando o body já é ACK). Um resultado interno de backpressure não pode ser enviado ao wire como novo status nem como ausência fictícia do peer.
- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/broker.ts:495-510`: troca de conexão já neutraliza o endereço da conexão antiga; `_onClose` verifica a identidade antes de remover a conexão atual. Reusar este lifecycle, não criar outro registro de peers.
- `/home/moli/sbox/CLiLde/Remote-pi/pi-extension/src/session/peer.ts:54-56,566-572`: plan/89 usa cap de 4 MiB, drain timeout de 10 s e admission por socket. Não alterar seu comportamento já aceito.

**CONFIRMED — experimento limitado:** Node `v26.8.1`, Linux, UDS local com leitor pausado, 32 writes síncronos de 524288 bytes (16 MiB ao todo): 32 retornos `false`, highWaterMark 65536, writableLength 16777216. `false` indica bytes aceitos com pressão; ignorá-lo permite continuar enfileirando. Não significa falha de entrega nem comprova processamento do destinatário. Socket, listener e diretório temporário foram fechados/removidos; a busca por diretórios `plan90-uds-pressure-*` ficou vazia.

- Receipt: `/tmp/plan90-stdlib-backpressure-20261126.json`, SHA-256 `e0bed64283986b2865b6883b8b25bd0c3b6b31f8bafe9f3005c4edeb3618ffae`.
- Reprodução do experimento de stdlib: `node /tmp/plan90-stdlib-backpressure-20261126.cjs` (usa somente UDS temporário, burst finito e deadline de 10 s; não executa código do projeto).
- Baseline broker SHA-256: `007e6ab3dd4b094b3641484cae6f0de50ba201d18b57772be1f3d682efbfba26`; broker_remote SHA-256: `418cd25f0f122e328346dd333fe27535a2daaf7ebaba6373ae3c583a58fac3a6`. São fingerprints do checkout atual, não arquivos originais restaurados.

**GUESS — hipótese falsificável:** um peer local lento pode fazer o Broker acumular buffers/recursos e atrasar outros peers, inclusive no caminho vindo do Relay. Refutar ou confirmar executando o Broker real: limitar o leitor, observar o writableLength do socket de destino e testar um peer saudável em paralelo. O experimento de stdlib não substitui esse teste.

**UNKNOWN:** impacto em dispositivos reais, P95 sob carga, limite de body/memória total e integração completa do Broker sob leitor lento. Não publicar números de performance inferidos.

## Estrutura esperada / escopo mínimo

- Executor: Extension, cwd `/home/moli/sbox/CLiLde/Remote-pi/pi-extension`, via wrapper de dispatch e somente após aceite. Sem sessão nova, push ou CI hospedado implícitos.
- Implementação limitada a `src/session/broker.ts`, ajuste necessário em `src/session/broker_remote.ts` e testes focados. Reusar socket, serialize, audit/callback e lifecycle existentes; uma pequena função de escrita/admission local ao Broker, não serviço/queue framework nem dependência nova.
- Cap inicial de **4 MiB** e stall timeout de **10 s**, alinhados ao plan/89. Por socket: no máximo um aguardando drain e uma coleção limitada de listeners/timer; nenhum write adicional enquanto esse socket estiver bloqueado, nenhuma fila alternativa e nenhum retry automático.
- Verificar cap antes de write; write `false` já aceitou esse frame, portanto não reenviá-lo. A semântica de `received` continua sendo admission no transporte existente, NÃO processamento pelo agente; não redefinir ACK como confirmação de drain.
- Mensagem não admitida por pressão/exceção sem prova de ausência não ganha `delivered` nem ACK `received`/`denied`. O chamador deve observar entrega desconhecida pelo timeout já existente.
- Resolver a lacuna do retorno remoto apenas internamente: resultado discriminado adicional ou equivalente tipado, consumido antes de construir AckBody para suprimir ACK indevido. Não adicionar status ao schema/envelope/wire; `unknown`/`timeout` interno nunca vira novo ACK transmitido. Testes devem provar a fronteira e manter denied para payload inválido/peer realmente ausente.
- Todas as sete escritas passam pela mesma admission; controles/ACK/fanout não podem ser uma via de fuga. Falha de envio de controle não gera ACK recursivo.
- Drain/error/close/timeout encerram e limpam os recursos; timeout/cap fecham apenas a conexão afetada pelo lifecycle existente. Conexão antiga nunca pode destruir/remover uma substituta. Encerramento do Broker não deixa timers/listeners/servidor pendentes.
- Limite declarado: buffers userland desta rota <= cap + um frame e recursos por socket limitados; não é limite de body nem da memória total do processo. Limite de mensagens grandes/produto fica fora deste plano.

## Passos com critério de aceite

### 1. Reproduzir antes de alterar

Preservar porcelain/diff e hashes atuais do executor, incluindo alterações já existentes de plan/80–89. Usar o Broker real com UDS temporário, leitor pausado e burst finito; não serviço do usuário. Registrar frame count/bytes, retornos de write, writableLength, listeners/timers e conexão de um segundo peer saudável. Timeout finito e cleanup obrigatório. RED deve falhar pela ausência do limite/admission; se o Broker já impuser limite por outro caminho, refutar a hipótese e não implementar especulativamente.

### 2. Corrigir o menor caminho comum

Cobrir as sete escritas com admission por identidade de socket. Resolver somente a passagem Broker→BrokerRemote necessária para entrega desconhecida. Aceite: ausência real ainda produz denied, write false não dispara replay, write não admitido não entra em audit/callback como entregue, nenhum ACK novo no wire, nenhuma mudança em Peer/registro/pairing/auth/criptografia.

### 3. Regressões causais e integração

- Cap exato e cap excedido antes de write; primeiro false admitido, concorrência subsequente não enfileira.
- Drain libera a mesma conexão; erro/close/timeout eliminam estado e todos os listeners/timers.
- Burst repetido com leitor lento permanece limitado; peer saudável recebe sem perda/duplicata; não prometer uma latência sem medi-la.
- Rota local, Relay inject, register_ack, probe, ACK, sistema e fanout não escapam da admission; controles não causam recursão.
- Remote pressão/throw sem prova de ausência não emite received/denied; timeout do remetente continua unknown. Payload inválido/peer ausente preservam comportamento negativo existente. ACK que entra pelo Relay não produz ACK-de-ACK.
- Fechamento tardio/timeout de conexão antiga não contamina substituta; shutdown deixa zero recursos do teste vivos.
- Regressões de plan/89 e roteamento cross-PC, ids/re, broadcast e audit continuam verdes.

### 4. Gates e entrega

No cwd Extension, usar entradas existentes: `pnpm test`, `pnpm typecheck`, `pnpm build`; executar também teste focado RED→GREEN e typecheck dedicado dos novos testes se necessário. Gates alteram artefatos de build: registrar/restaurar apenas deriva própria, nunca sobrescrever modificações do usuário. Na raiz, somente revisão documental/evidências, sem executar esses comandos.

Result file `.orchestration/results/90-broker-outbound-backpressure.md`: baseline/patch, RED literal, GREEN, contagens reais, comando/ambiente, sete pontos cobertos, hashes, delta de porcelain, limpeza e limites. Revisão independente deve conferir integração real e fronteira ACK, não apenas exit code de mocks.

## Definition of Done

- [x] Evidência estática e experimento finito de stdlib registrados, com limites explícitos.
- [x] Contexto Extension de implementação disponível via worker isolado (fallback pi-subagent autorizado pelo usuário em 2026-11-26 porque nenhum cliente Cockpit estava anexado).
- [x] Hipótese confirmada/refutada no Broker real; RED causal preservado antes do patch.
- [x] Admission cobre sete escritas, limita buffer/recursos e preserva cleanup/isolamento.
- [x] Fronteira BrokerRemote não fabrica ausência/sucesso nem transmite status ACK novo.
- [x] Integração slow-reader, regressões e gates reais passam; deriva do usuário preservada.
- [x] Result file e revisão independente aceitos; status/notebook fechados com limites.

## Próximos planos

Plan/79 continua pendente de transporte/contexto Infra/CI autorizado; não foi implementado nem cancelado. Body size/chunking e validação real mobile/slow-link exigem discussão/medição separadas. Sem hipótese confirmada no Broker, encerrar este rascunho como refutado em vez de inventar um patch.
