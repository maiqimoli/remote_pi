# 80 — Remote-pi mesh: estabilidade, interação e latência

**Status:** concluído e aceito independentemente no escopo local Linux/Node26 (2026-11-24). W0/W0a/W1/W2 aceitos; W3 aceito somente para as medições locais registradas. Node22, Windows e runtime/latência cross-PC reais continuam sem medição. Sem commit/push/publicação.
**Revisão inicial (histórica):** reviewer nativo Pi, run
`03958da0-29a8-42cc-be43-30fc0ba59184`; relatório em
`.orchestration/results/80-mesh-sit-review.md` e `/tmp/rp-plan80-review.md`.
**Executor concluído:** worker nativo Pi isolado em `pi-extension/`, run
`495f9b4b-e811-47f2-b8b4-b166aac8279b`, task
`80-w0-ownership-fix`; resultado gravado em
`.orchestration/results/80-w0-ownership-fix.md`.
**Revisão final concluída:** contexto independente preservado, cwd `pi-extension/`,
run de retomada `30c1c143-88de-4a73-800f-47be4c7401aa`, task
`80-w0-ownership-review`; relatório final gravado em
`.orchestration/results/80-w0-ownership-review.md`.
W0/W0a/W1/W2 aceitos e W3 aceito no escopo local medido; nenhum blocker
in-scope encontrado. O revisor não alterou source.
O run inicial `0841947a-cc15-4aee-86d8-47cb683516a1` expirou com
`Subagent timed out after 1800000ms.` sem relatório final. Retomada via
`resume`, na mesma sessão, para salvar checkpoint e completar somente as
verificações faltantes; nenhuma aprovação final é inferida do timeout.
Evidência do executor: 965 testes passed / 3 skipped, 50 arquivos;
16 processos: 1 leader / 15 followers / roster compartilhado;
build e typecheck passaram. Não substitui a revisão independente.
O run anterior `95a21f93-d822-4591-9287-91a16b3506e0` deixou de estar
retido; consulta de status retornou `Async run not found. Provide id or dir.`.
Não foram encontrados processos do executor antigo. Cockpit/cmux não estão
disponíveis neste host e os peers atuais não são workers verificados deste
subprojeto; mantém-se o caminho nativo Pi já usado neste plano, sem abrir
terminais ou instalar outro sistema. Um único writer, preservando o diff atual.
Histórico: run `0f3f6131-2c1f-40ff-9e95-eb334b7e1838`, sessão original
`a72ee278-5676-48ce-bcf9-35adb5f57d2d`.
W0/W3 e aceite final encerrados dentro do escopo explicitamente medido;
mudanças continuam não commitadas. A revisão final reutilizou apenas recibos
próprios após confirmar HEAD/mtime e ausência de alterações no source.
O pai recalculou o fingerprint SHA-256 dos 12 arquivos revisados e confirmou
igualdade com o relatório: `85912458b0867d6aea412e14dfd6ee68cbafc6d7c28bbdb75872cf5f70141536`.
A revisão inicial é evidência histórica, não validação da correção atual.
O timeout permaneceu histórico e não foi usado como evidência de aceite.
**Prioridade do usuário:** estabilidade, interação, tempestividade (2026-11-23).
**Executor desta entrega:** Extension, dentro de `pi-extension/`.

## Contexto

A próxima melhoria deve beneficiar os agentes conectados pelo Remote-pi,
não depender do uso do Cockpit. Cockpit continua opcional; não será criado um
novo terminal, serviço ou sistema de agentes para executar este plano.
`plan/79-ci-branch-contract-coverage.md` continua pendente, mas não é a próxima
frente. Quota/history/trend, `remote_quota` e localização já foram entregues.

Observação de execução: `list_peers` mostrou oito peers; o candidato
`/home/moli/sbox/CLiLde@CLiLde` confirmou entrega de uma pergunta exploratória.
Isso não confirma seu papel de worker do projeto nem uma resposta semântica.
Não usar esse endereço como identidade/autorização, nem reconstruir endereços.

### Evidência localizada

- `pi-extension/src/session/peer.ts:48-50`: timeout de request 30.000 ms,
  ACK 5.000 ms, primeira tentativa de failover após 100 ms.
- `pi-extension/src/session/peer.ts:511-533`: `_onSocketClose` verifica o socket
  corrente, tenta `_joinOrLead()` uma vez e, se falhar, captura o erro sem nova
  tentativa. A própria captura registra que o peer fica desconectado.
- `pi-extension/src/session/broker.ts:513-555`: destino local inexistente ou
  falha síncrona de escrita não recebem ACK negativo; o emissor espera o
  timeout. `remoteRouter.tryRouteOutbound` tem prioridade e deve continuar
  responsável pelas rotas cross-PC.
- `pi-extension/src/session/peer.ts:207-215`: JSDoc ainda descreve busy-drop;
  `pi-extension/src/session/broker.ts:534-547` implementa a semântica confiável
  do plan/34: peer ocupado recebe a mensagem para um turno futuro.
- `pi-extension/src/session/peer.ts:54-61` já fornece `AckResult.id`;
  `pi-extension/src/session/tools.ts:236-247` não o inclui em `SendDetails`.
- `pi-extension/src/session/broker.ts:18-27,606-623` já oferece `PeerInfo` e
  `peers_detailed`; `pi-extension/src/session/tools.ts:262-306` só expõe strings.
  Campos existentes: `address`, `cwd`, `name`, `pc?`; não há role/working aqui.

Estas são constatações de código, não reprodução de falha em sessões reais.
Não foi concluído benchmark de latência: uma série de chamadas idênticas a
`list_peers` foi interrompida pelo guardrail do harness. Não inferir P95 nem
RTT de rede desse experimento; usar sockets isolados no teste do executor.

## Estrutura esperada

Reutilizar `SessionPeer`, `Broker`, `AckResult`, `PeerInfo` e testes existentes.
Arquivos de implementação: `pi-extension/src/session/peer.ts`,
`pi-extension/src/session/broker.ts`, `pi-extension/src/session/tools.ts` e os
respectivos testes. Atualizar a skill/docs dentro de `pi-extension/` somente
para explicar o comportamento efetivamente entregue.

Não adicionar dependência, broker novo, fila persistente, heartbeat de alta
frequência ou protocolo de tasks. Não alterar pairing, auth, chaves, LAN/relay
fallback nem o escopo local do broadcast. `busy` permanece no tipo/parser para
compatibilidade mista; não deve voltar a justificar perda ou reenvio automático.

## Passos com critério de aceite

### W0 — Recuperar conexão após falha transitória de eleição

1. Adicionar teste isolado que força duas falhas transitórias em `joinOrLead`
   e permite sucesso na terceira; demonstrar o defeito antes da correção.
2. Substituir a tentativa única por recuperação single-flight enquanto o peer
   estiver ativo. Reutilizar 100 ms iniciais; backoff exponencial até 2.000 ms,
   com jitter pequeno. Não bloquear o turno do agente nem criar outro broker.
3. Cancelar recuperação em `leave`, teardown/unload e substituição do socket.
   Preservar o guard de identidade do socket e impedir rejoin duplicado durante
   `rename`. Verificar também se o handshake já tem deadline/cancelamento;
   um attempt pendurado não pode impedir futuras tentativas ou o encerramento.
4. Falha deve ser observável por log/status existente, sem corpo de mensagens,
   credenciais ou loop de logs. Reconexão bem-sucedida dispara `onReconnect`
   uma vez; consumers continuam reconsultando estado pelo hook existente.

**Aceite:** terceira tentativa recupera o peer; um único loop de recuperação;
`leave` durante backoff não cria nova conexão; rename/reconnect não produz
`#N`/ghost peer indevido. Em 30 ciclos isolados de start/failover/leave,
nenhum peer órfão ou timer/socket mantido após encerramento. Testes usam relógio
controlado para backoff e sockets temporários para lifecycle real.

### W0a — Ownership da eleição concorrente após socket órfão

O defeito residual observado na revisão integra W0; não basta repetir os
30 ciclos sequenciais de recuperação de um único follower.

1. Criar um socket Unix em diretório temporário, aguardar o listener e encerrar
   somente o processo de teste proprietário para deixar um orphan real.
   Disparar 16 contendores; incluir execução em processos distintos para que
   um mutex apenas em memória não produza um falso aceite cross-process.
2. Serializar re-probe, decisão de stale, unlink e bind com a menor primitiva
   de ownership segura. Só conexão recusada/endpoint ausente prova stale;
   timeout, permissão negada ou tipo inesperado devem falhar fechados, sem
   apagar arquivo comum, symlink ou socket de owner vivo.
3. Exercitar dono do lock que cai antes/depois de bind; release/cancelamento
   atrasado do proprietário anterior não deve apagar recurso do sucessor.
   Cancelamento e falha de bind fecham handles antes de liberar ownership.
4. Garantir que todos os followers observem um único roster e que leave/abort
   durante espera encerre o contender sem reconnect tardio, timer ou lock vivo.
   Nunca usar os sockets/locks da mesh real em ensaios destrutivos.

**Aceite:** exatamente um leader e 15 followers no cenário de 16 contendores
com orphan real; um único roster compartilhado; recovery funciona após morte
do owner; zero recursos de teste restantes. Publicar os testes que demonstram
os invariantes, repetir sob concorrência e identificar limites de plataforma.
Node 22/Windows só recebem aceite de runtime se realmente executados; análise
estática e execução Linux/Node 26 não substituem essa evidência.

### W1 — Falhar cedo quando o destino local é conhecido como ausente

1. Depois da decisão de roteamento cross-PC, unicast para um endereço local
   inexistente recebe ACK `denied` imediatamente pelo caminho de ACK existente.
2. Falha síncrona de escrita pode receber `denied` apenas quando a escrita
   comprovadamente não foi aceita. Escrita ambígua não vira falso sucesso ou
   conclusão: manter resultado desconhecido/timeout e documentar a limitação.
3. Preservar broadcast/multicast fire-and-forget, self-loop guard, origem de ACK
   verificada e erros cross-PC assinados. Não adicionar estado wire ou inventar
   `not_authorized`/`offline` para uma falha local.

**Aceite:** teste com timeout de 5 s obtém `denied` para destino local inexistente
sem esperar o timer de ACK; timers/pending entries são removidos. Peer online,
peer ocupado, broadcast, rota LAN e fallback relay mantêm a semântica anterior.

### W2 — Feedback utilizável sem prometer conclusão

1. Acrescentar `message_id` e `ack_elapsed_ms` opcionais aos detalhes de unicast
   do `agent_send`, usando o `AckResult.id` existente e relógio monotônico para
   duração. Medir ACK, não tempo de execução do LLM. Não expor payload em logs.
2. Texto distingue `received` (entregue/enfileirado, não processado), `denied`
   (recusado) e `timeout` (sem confirmação, resultado desconhecido). Uma reply
   com `re` é o sinal correlacionado de resposta, não o ACK.
3. Oferecer `list_peers` detalhado por opção explícita, preservando a saída
   enxuta/`peers` default. Validar e reutilizar `peers_detailed`, filtrar self
   por `address`, aceitar broker legado sem esse campo. Não derivar role ou
   working de cwd/name; não dividir strings opacas para descobrir o host.
4. Corrigir JSDoc de busy-drop e a alegação de notificações de presence no tool.
   Presence continua consulta passiva; working vem do room_meta, não do broker.

**Aceite:** testes provam correlação por id/re, duração não negativa, recepção
ocupada sem retransmissão, retorno detalhado sem parsing de endereço e fallback
legado. Não declarar "processando" ou "concluído" a partir de `received`.

### W3 — Verificação integrada e medidas

O executor roda, de dentro de `pi-extension/`, typecheck e suíte Vitest. Use
sockets temporários, não os oito peers reais, para ensaios destrutivos.
Cenários: broker reinicia; eleição falha duas vezes; receptor ocupado; destino
local ausente; socket substituído durante recuperação; leave no backoff;
ACK/reply fora de ordem; LAN indisponível com relay disponível.

Registrar 100 envios pequenos numa conexão local isolada já estabelecida,
com ACK/request medidos separadamente: mínimo, mediana, P95, máximo, perdas,
duplicatas e ambiente. Meta inicial de investigação: ACK P95 <= 100 ms e
`denied` de destino local ausente P95 <= 100 ms; publicar resultado real, não
"verde" presumido. Essas metas não são SLA de internet nem de resposta do LLM.
Um broker disponível deve recuperar em <= 3 s no cenário controlado após duas
falhas transitórias. Latência cross-PC é medida separadamente, sem prometer SLA
antes da medição e sem probes de quota/z play.

## Revisão inicial independente — 2026-11-23 (histórica)

- **P1 residual, pré-existente:** `pi-extension/src/session/leader_election.ts:30-35`
  e `pi-extension/src/session/leader_election.ts:123-127` podem unlinkar o socket
  de outro concorrente após probes stale.
  Repro isolado `/tmp/rp-plan80-election-repro.ts` criou um socket real órfão
  (SIGKILL somente de processo de teste) e retornou **16 leaders / 16 contenders**,
  tanto no código atual quanto em `c3308f26`. Isso invalida aceite amplo de W0;
  os 30 ciclos sequenciais com um follower não cobrem concorrência de ownership.
- **Correção delimitada:** serializar re-probe/unlink/bind por socket, com ownership
  seguro entre processos e cancelamento/release/crash sem apagar recursos de
  sucessores. Adicionar regressão de socket órfão com concorrentes reais e um
  único leader/roster; manter os testes W1/W2/LAN. Sem dependências, serviços ou
  novas filas. Revisor não alterou código; correção voltou ao mesmo executor.
- **Verificação independente do baseline:** typecheck passou; 197 testes focados;
  suíte completa 49 arquivos, **944 passed / 3 skips Windows existentes**.
  Repro de rename com eventos antigos data/error/close preservou socket e roster.
- **Medições independentes locais:** 100 ACKs online P95 **0.277678 ms** e
  100 denied locais P95 **0.169390 ms**, sem perdas/duplicatas; recuperação após
  duas falhas, tentativa 3, **725.747253 ms**. Não são SLA de internet/LLM.
  Gates e medições serão repetidos após a correção de ownership.
- **Suspeita descartada:** exceção de Windows drive em
  `pi-extension/src/session/broker.ts:521-527` existe em `c3308f26`, é intencional
  e já tem teste; não é regressão deste patch. APIs novas são compatíveis com
  Node22 por inspeção estática; runtime Node22/Windows/cross-PC não foi medido.

## Aceite independente final — 2026-11-24

Evidência canônica: `.orchestration/results/80-w0-ownership-review.md`.
O parent conferiu o relatório completo e a correspondência do fingerprint com
os 12 arquivos atuais; não executou testes/builds de subprojeto pela raiz.

- W0/W0a: recuperação/cancelamento/ownership/lifecycle aceitos; três repetições
  extras de contenção executaram nove casos, incluindo seis eleições de 16
  processos com owner morto antes/depois do bind. Todas: 1 leader / 15 followers,
  roster completo compartilhado e limpeza dos recursos de teste.
- W1/W2: ACK negativo local, roteamento cross-PC-first, id/re/metadados,
  feedback e discovery compatível aceitos; ACK não implica execução concluída.
- Gates independentes: 220 testes focados; 965 passed / 3 skipped / 968 total,
  50 arquivos na suíte completa; `pnpm build` e `pnpm typecheck` passaram.
- Ambiente: Linux `7.1.5+kali-amd64`, x64, Node `v26.8.1`, pnpm `12.14.0`;
  socket Unix temporário, conexão estabelecida, envios sequenciais, payload `x`.
- 100 amostras por operação; min/mediana/P95/max (ms): ACK recebido
  `0.094449 / 0.139101 / 0.264445 / 0.758677`; denied local
  `0.074864 / 0.109950 / 0.155662 / 0.231097`; broker request/reply
  `0.061446 / 0.074497 / 0.150501 / 1.555645`.
- ACK/denied: zero perdas/duplicatas, IDs únicos e mapas pending vazios.
  Request: 100/100 resolvidos e pending vazio; duplicatas de reply não foram
  instrumentadas separadamente. Não substituir request por ACK.
- Recuperação controlada após duas falhas: terceira tentativa em `743.129734 ms`,
  um único reconnect hook; P95 ACK/denied < 100 ms e recuperação < 3 s neste ensaio.

Limites mantidos: Node22/Windows/runtime cross-PC reais não executados; nenhuma
SLA de LAN/internet/LLM/tempo de execução inferida. Ownership aceito para
participantes corrigidos em filesystem POSIX local, não para contenders legados
misturados, rewrites externos arbitrários, filesystem de rede ou outro consumer
raw/cwd singleton. PID reuse/permissão incerta falham fechado e podem adiar a
recuperação. Sem probes no mesh vivo; sem processos/sockets/locks de teste
remanescentes; sem alterações do revisor no source, commit, push ou publicação.

## Definition of Done

- [x] Prioridades e evidência delimitadas; entrega verificada no escopo local explícito.
- [x] W0 reproduzido, corrigido e testado sem leaks/ghost peers no escopo Linux/Node26.
- [x] W1 ACK negativo local imediato com regressões de roteamento protegidas.
- [x] W2 feedback correlacionável e discovery detalhado compatível.
- [x] W3 typecheck/suíte e medidas locais com ambiente/resultados registrados.
- [x] Resultado do executor revisado independentemente e documentação do comportamento atualizada.

## Próximos planos / limites

App recebe melhorias de UX de conexão e atividade somente após esta base; usar
`room_meta.working` existente, sem amarrar atividade ao ACK. Reconciliação de
presence cross-PC/latência mobile deve partir de medidas, não de poll agressivo.
Plan/79 volta à fila quando o trabalho de mesh estiver verificado. Push,
publicação e criação de sessões não são autorizados por este documento.
A raiz continua planejamento-only; os passos acima pertencem ao executor no
subprojeto Extension, nunca a um workaround que edita código pela raiz.
