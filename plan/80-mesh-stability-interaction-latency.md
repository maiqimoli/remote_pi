# 80 — Remote-pi mesh: estabilidade, interação e latência

**Status:** planejamento concreto; implementação ainda não executada.
**Prioridade do usuário:** estabilidade, interação, tempestividade (2026-11-23).
**Próximo executor:** Extension, dentro de `pi-extension/`.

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

## Definition of Done

- [x] Prioridades e evidência estão delimitadas; implementação segue não entregue.
- [ ] W0 reproduzido, corrigido e testado sem leaks/ghost peers.
- [ ] W1 ACK negativo local imediato com regressões de roteamento protegidas.
- [ ] W2 feedback correlacionável e discovery detalhado compatível.
- [ ] W3 typecheck/suíte e medidas com ambiente/resultados registrados.
- [ ] Resultado do executor revisado e documentação do comportamento atualizada.

## Próximos planos / limites

App recebe melhorias de UX de conexão e atividade somente após esta base; usar
`room_meta.working` existente, sem amarrar atividade ao ACK. Reconciliação de
presence cross-PC/latência mobile deve partir de medidas, não de poll agressivo.
Plan/79 volta à fila quando o trabalho de mesh estiver verificado. Push,
publicação e criação de sessões não são autorizados por este documento.
A raiz continua planejamento-only; os passos acima pertencem ao executor no
subprojeto Extension, nunca a um workaround que edita código pela raiz.
