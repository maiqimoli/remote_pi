# 82 — Mobile: catálogo de modelos atualizado por dispositivo

**Status:** **concluído e aceito no escopo local App — DoD 6/6** (2026-11-24). Revalidação: cmux ausente; Cockpit retorna `cockpit: no Cockpit client attached to this host`. O fallback nativo App foi explicitamente anunciado nesta solicitação, usando somente o subagent já fornecido pelo harness, sem pane/CLI/agente externo novo. Cwd do writer: `/home/moli/sbox/CLiLde/Remote-pi/app`; run original `6f00a0b1-f2b6-458a-9f83-3c0e9dcb9102` expirou (`Subagent timed out after 1800000ms.`), retomado na MESMA sessão como `33338f9e-7d29-4035-862a-0103e1498b7a` (também expirou: `Subagent timed out after 600000ms.`; relatório writer parcial, sem terceiro writer). Reviewer readonly independente `36348723-3854-48ae-8660-642635a6259c`, mission `0f1bcfdb-d49b-473e-986d-ba1001156906`, cwd App, limite900000ms, concluído com verdict **ACCEPTED — limited App scope** no relatório `.orchestration/results/82-mobile-model-catalog-review.md`, sem source edits, mission `b10250fa-5042-4c99-b6fc-b516b72bab63`, limite1800000ms; relatório `.orchestration/results/82-mobile-model-catalog-fix.md`. Root continua planejamento-only; não há autorização para mutação Infra/Relay/Extension ou publicação. DoD fechado no escopo local App após verificação e revisão independente; limites externos abaixo não estão aceitos. Checkpoint App lido pelo parent: core implementado (autoatualização/lifecycle/scopedcache/single-flight/preview/localização), baselines novos falharam contra conteúdo original, intermediários focused53/picker11 passaram; receipts finais do writer recuperados: focused62/full585/buildAPK/format exit0; analyze comum exit1, inicialmente88 depois83 infos (nenhum error/warning segundo classificação pendente de confirmação independente). CI App já usa `flutter analyze --no-fatal-infos` (`.github/workflows/app-ci.yml:83-86`), não mudou policy nesta rodada. Manifest373 arquivos tracked App antes `ce628d68a6f48314749c0ad3a6a8fbaa0fd22cf420b6c95d00d76542698c59ec` / depois `0d07082dbeda68df631ccb56fcaafc3e319aa69fc085118e504990a7b4314537`,13 paths alterados. Parent recalculou373/current e todos os hashes por arquivo: MATCH, zero ausentes/mismatches, nenhum source App untracked. Reviewer confirmou baseline infos/regressões causais/gates/source/preservação/limpeza e aceitou App local. Parent leu formal report e recalculou novamente373/current após conclusão: MATCH `0d07082dbeda68df631ccb56fcaafc3e319aa69fc085118e504990a7b4314537`, zero mismatches. Writer report permanece parcial como histórico; aceite vem da evidência independente, não de inferir conclusão dos writers.

**Verificação paralela Relay (somente leitura):** run `1520e394-e7a6-49b6-be19-12e211d92dba`, mission `3411f119-bad9-4228-ae38-6359c885ce06`, cwd `/home/moli/sbox/CLiLde/Remote-pi/relay`, limite1200000ms; relatório `.orchestration/results/82-relay-validation.md`. Inspeção/gates existentes de conexão/backpressure/limites/dual-stack/auth/metrics, sem alteração source/config/CI ou live mesh. Verificação concluída: **116 passed/0 failed/0 ignored**, build/fmt/clippy estrito passed; focused15+3+2 (subset, não somar ao total). Parent recalculou o fingerprint de32 arquivos Relay: `105f58f95e693bcaf64fdc5053c127c2e3bc8030532eda36df939c523f5f1f1e`, igual ao relatório. É validação local Linux/Rust1.100, não certificação operacional global. GapP2 confirmado por source: fila outbound unbounded (`relay/src/handlers/peer.rs:156`, `relay/src/peers/registry.rs:272`) e sends semdeadline (`relay/src/handlers/peer.rs:411,419`); não houve teste deexhaustion/OOM nem alteração de política nesta lane. IPv6/device/cross-PC/long-fault acceptance segue não executado. Relatório do writer App continua parcial após dois timeouts; relatório independente formal ACCEPTED e DoD local App 6/6 fechado. Não há terceiro writer ou nova implementação Relay.

**Fechamento independente (2026-11-24):** focused **62 passed**, full **585 passed** (focused é subset), ambos0fail/skip; CI analyze existente `--no-fatal-infos --no-pub` exit0, **83 infos herdados / 0 errors / 0 warnings**; formatter8files/0changed exit0; `git diff --check` exit0. Os83 diagnostics correspondem ao before/HEAD, e5 infos introduzidos do recibo inicial88 foram removidos; analyze comum continua exit1, não foi chamado de green. SDK Flutter3.50.0/Dart3.14.0/Linux. APK debug validado por receipt/build exit0, ZIP válido284612633bytes; reviewer não recompilou nem instalou. Fingerprint373 App matches before/after-manifest e final,13 dirty tracked paths/no untracked App source/index vazio; porcelain repo pre/post idêntico e work herdado preservado. Nenhum serviço/controller/polling vivo ou fixture tracked órfão; apenas report e cache/logs de auditoria próprios. Evidência detalhada: `.orchestration/results/82-mobile-model-catalog-review.md`, `app/.dart_tool/plan82/review-independent/fingerprint.json`. **Não é aceite Android/iOS real, cross-PC, SLA/origin-freshness wire, Relay runtime global ou plan79/hosted CI.**

## Contexto

Interpretação/default explícito da solicitação: sincronizar **catálogo de modelos utilizáveis e modelo atual**, por dispositivo/room. Não é baixar pesos de LLM para o telefone, copiar credenciais, trocar automaticamente o modelo em uso, nem adicionar contas/armazenamento de catálogo no Relay.

O projeto já tem as duas primitivas necessárias:

- `pi-extension/src/index.ts:2387-2403`: `model_select` chama `_setCurrentModel`, atualiza metadata e faz broadcast; uma conexão futura recebe o modelo atual. Preservar esse caminho.
- `pi-extension/src/actions/handlers.ts:295-343`: `handleListModels` usa registry da sessão viva, refresh assíncrono limitado por corrida de 8000ms, snapshot/getAvailable e projeção wire existentes. Já busca mudanças da origem quando recebe `list_models`; não implementar um segundo registry.
- `app/lib/data/actions/actions_repository.dart:13-21,296-310`: cache por peer/room durante sessão; invalida por setModel local, mudança do **modelo atual** na metadata, ou forceRefresh manual. Mudança só do **conjunto disponível** não é, por si, um invalidador.
- `app/lib/ui/chat/quick_actions/widgets/model_picker_sheet.dart:42-67`: abre com `forceRefresh:false` e Future único; a troca de Future ocorre no refresh manual. Não há assinatura automática de catálogo ou timer nesse arquivo.

Lacuna confirmada: catálogo pode continuar antigo quando configuração/modelos disponíveis mudam sem mudança do modelo atual. Reabrir usando cache ou manter o picker aberto não obriga uma consulta nova. O write-back ` _modelsCache[_sessionKey()] = result` reavalia a chave depois do await; é um risco a testar contra a ordem de troca de canal/room, **não** um bug já reproduzido nesta inspeção.

Relay não interpreta o catálogo: `relay/README.md:21-39` mantém `ct` App↔Pi opaco; persiste somente autorização Owner-signed de membership, não mensagens/modelos/segredos. Reutilizar o transporte criptografado existente. Não mudar identidade, pareamento, ACK, auth cache, routing, wire ou persistência para este plano.

## Estrutura esperada

Implementação **App-first**, confinada a `app/` por um worker App existente:

- `app/lib/data/actions/actions_repository.dart`: freshness do cache e single-flight por peer/room/época de conexão; resultado tardio não entra na chave atual por conveniência.
- `app/lib/ui/chat/quick_actions/quick_actions_viewmodel.dart` e `app/lib/ui/chat/quick_actions/widgets/model_picker_sheet.dart`, conforme a superfície real existente: refresh inicial/retomada/reconexão e renderização sem piscar/reordenar seleção desnecessariamente.
- Pontos existentes de lifecycle/ConnectionManager: usar assinaturas já disponíveis; não criar outro serviço de sync, armazenamento local persistente ou arquitetura SSOT paralela.
- Testes existentes em `app/test/data/actions/actions_repository_test.dart`, `app/test/ui/chat/quick_actions/quick_actions_viewmodel_test.dart` e `app/test/ui/chat/quick_actions/quick_actions_sheet_test.dart`; acrescentar apenas casos necessários, com relógio/fake channel controlados.

A extensão é contexto e compatibilidade, não writer desta wave. Só despachar mudança Extension se um teste demonstrar lacuna real na fonte; então escopo/plano devem registrar esse fato antes de ampliar. Relay/Infra/.github não recebem implementação aqui.

## Passos com critério de aceite

### 1. Snapshot e regressões antes da alteração

Ler instruções App e decisões vigentes; preservar todos os trabalhos herdados/staged/untracked. Reproduzir catálogo antigo com modelo atual inalterado: consulta inicial retorna A; origem muda para A+B ou remove A; picker reaberto/aberto continua com cache sem consulta nova no baseline. Testar também desconexão/reconexão e troca de peer/room com resposta tardia. Invalidar a hipótese de cross-write se as garantias existentes já a impedem; não inventar interleaving impossível.

**Aceite:** evidência baseline/fix vinculada aos mesmos testes e source; nenhuma chamada de produção/live mesh, credencial real ou dispositivo alheio.

### 2. Freshness e ownership de requisição

Manter `listModels({bool forceRefresh = false})` compatível. Capturar peer/room/época que originaram a requisição; coalescer requisições compatíveis em voo; força de refresh não criar fila/overlap ilimitado. Não gravar resposta A sob chave B depois de await. Invalidar/inutilizar freshness no limite de conexão e encaminhar cancelamento/timeout pelo contrato atual.

Default inicial: cache reutilizável no máximo **30s** após uma consulta bem-sucedida; abrir picker/retomar/reconectar consulta forçada, independentemente dessa idade. Se o ciclo do picker tornar TTL desnecessário em todos os leitores reais, preferir a solução mais simples demonstrada e registrar a razão. Não usar timestamp futuro ou falha para renovar freshness. Dado último conhecido pode servir de preview, não ser apresentado como prova de origem atualizada.

**Aceite:** nenhum resultado atravessa peer/room/época; chamadas concorrentes não duplicam refresh da mesma sessão; falha/disconnect deixa pending/timers limpos e permite retry normal. Metadados/credenciais não cruzam dispositivos.

### 3. Picker reativo e atualização visível

Exibir preview cacheado quando útil, disparar refresh ao abrir e ao voltar ao foreground com picker visível. Na reconexão, refrescar apenas a sessão/dispositivo em uso; não consultar todos os peers. Enquanto picker estiver visível, foreground e online, revalidar via `list_models` existente a cada **5s** (default explícito), sem sobrepor requisição em voo. Parar timer ao fechar, trocar contexto, suspender, desconectar ou dispose; retomar sem acumular callbacks. Reusar lifecycle/observáveis existentes.

Catálogo igual não deve resetar busca, filtro, scroll, seleção ou renderizar tela vazia. Alteração real de provider/id/nome/capacidade deve atualizar a lista. Falha/timeout mantém último conhecido rotulado e oferece retry; offline desabilita troca de modelo. Não selecionar silenciosamente outro modelo se o atual sumir da lista; manter indicação atual e tratar `model_set` conforme erro existente.

**Aceite:** adição/remoção/renomeação/auth disponibilizando/removendo modelo aparecem sem pull manual, incluindo mudança com modelo atual inalterado. Troca no TUI continua refletida no caminho `model_select` já existente. Sem polling background global, nova dependência, segredo no wire/log, nova mensagem de protocolo ou storage Relay.

### 4. Verificação e orçamento de atualização

Com fake origem que responde em até 1s: abertura/retomada/reconexão disparam consulta imediatamente; alteração durante picker visível aparece até **5s + tempo da resposta**, salvo outra consulta já em voo. Testar o limite com relógio falso e sequência determinística, não sleep frágil. Instrumentar contagem de consultas e recursos, não apenas comparar screenshot.

Os números acima são critérios controlados, **não SLA universal**: fonte atual pode aguardar refresh até 8000ms e retornar snapshot anterior se falhar; App tem timeout padrão15s (`app/lib/data/actions/actions_repository.dart:137`). Sem alteração wire não há recibo de freshness do snapshot remoto. Se “timely” exigir push estrito do disco/provedor, isso é uma wave separada Extension+App com decisão explícita, não prometer aqui. Estado foreground/lifecycle real precisa de smoke em mobile; mocks não certificam runtime Android/iOS.

Rodar suites focadas existentes, `flutter analyze`, suite completa `flutter test` e gate de build compatível com ambiente/instruções App, sempre **do cwd App** e com timeout finito. Registrar comando/SDK/exit/count e gates indisponíveis honestamente, sem invocar build/test da raiz. Referenciar `plan/78-app-ci.md` sem alterar CI ou usar hostedrun como autorização de publicação.

**Aceite:** source fingerprint antes/depois das verificações, recursos próprios removidos e diff-check; revisão independente App read-only aceita a mesma versão, sem adotar verdict do writer. Nenhum commit/push ou execução em peers não verificados.

## Definition of Done

- [x] Fonte atual, broadcast existente, cache e lacuna de atualização identificados; limites separados de hipóteses.
- [x] Baseline/fix: catálogo muda sem mudança do modelo atual, automaticamente no mobile (origem controlada; não smoke real-device).
- [x] Abertura/foreground/reconexão e single-flight/freshness por dispositivo/room/época verificados.
- [x] Picker visível atualiza sem flicker ou perda de seleção; suspenso/offline/dispose remove timer/observadores/callbacks órfãos. Requisição já despachada e compartilhada pode concluir ou expirar pelo timeout existente15s; não há cancelamento remoto novo.
- [x] Regressões App, análise/build possíveis e smoke controlado executados; smoke Android/iOS/cross-PC não executado, explicitamente fora deste aceite.
- [x] Revisão independente/source fingerprint aceitos; evidência e status atualizados.

## Próximos planos / Relay

Relay já possui handshake/auth, roteamento de mensagens, membership, limites e `/health`; ausência de TODO no source não é certificação operacional. Verificação local readonly Relay desta rodada concluída:116 testes, fmt/build/clippy passaram no fingerprint acima; não é certificação runtime de produção/cross-PC/IPv6/slowclient. Na próxima rodada priorizar **verificar** CI da branch/contratos, conexões longas/reconnect, clientes lentos/backpressure/limites, dual-stack e métricas operacionais, sem presumir bugs ou reescrever módulos já funcionais. `plan/79-ci-branch-contract-coverage.md` segue bloqueado por contexto Infra/CI; `plan/75-relay-dual-stack.md` é contexto, não autorização de refazer dual-stack. A demanda de catálogo mobile não justifica mover dados/modelos/segredos para Relay.
