# 81 — Cwd singleton: ownership na recuperação de socket órfão

**Status:** concluído e aceito independentemente em 2026-11-24, no escopo POSIX local cooperativo executado em Linux/Node26. Sem blocker de código no escopo; Node22/Windows/macOS e cross-PC não medidos.
**Executor:** Extension, cwd `pi-extension/`; um writer isolado, revisor independente depois. Mantém-se o fallback nativo Pi já usado em plan/80, sem panes/sistema novos. Não autoriza escopo Infra/CI, publicação ou mudança de decisões de produto.
**Scout concluído:** run `94e9a22c-447a-4db8-b978-a6e171f1e16a`; evidência em `.orchestration/results/81-cwd-ownership-scout.md`.
**Writer:** run original `bd2180bc-4340-4ad7-8f8d-747cbfa6304f`, mission `ae2b13e5-c2bb-4a08-aeb4-aa655525a1a4`, encerrado por timeout de 900000ms após checkpoint 2. Mesma sessão retida retomada como `e5d92db6-421d-4bf6-a5bf-17cedbe6626f`, apenas para regressão final/gates/relatório. Resultado `.orchestration/results/81-cwd-ownership-fix.md`; não é aceite independente.
**Writer concluído (autoverificação):** retomada `e5d92db6-421d-4bf6-a5bf-17cedbe6626f` entregou relatório final. Focused 106 / 8 arquivos; callers 197 / 3 arquivos; full 975 passed + 3 skipped / 978 total / 51 arquivos; build/typecheck OK. Repetição extra de real-orphan 3 comandos × 3 rodadas, exatamente 1 winner em cada. Shared callback motivado por socket chmod000 REAL; teste timer adia evento REAL por 800ms para verificar timeout existente de 500ms. Limites Linux/Node26 e cooperating local POSIX; não é aceite independente.
**Revisor independente:** original `247b4f34-085e-4e2d-9beb-6839279183f6`, mission `1565cb9a-8272-458c-9b17-d7d9f242e4f3`, encerrado após 900000ms; mesmas verificações retidas retomadas em `d61ea821-83b7-4c1c-ba86-7151f36332f8` para finalizar recibos/cleanup/relatório. Retomada concluída: verdict formal **FINAL — ACCEPTED**, source-bound, focused106/full975+3skip/callers197/build/typecheck aprovados; ELOOP real recusado sem remover symlink. Parent recalculou o fingerprint atual16 e cada hash: correspondência integral. Resultado `.orchestration/results/81-cwd-ownership-review.md`. Censo amplo /tmp não equivale a recursos pertencentes à task; usar nomes/PIDs exatos, sem apagar diretórios alheios. Source atual16: `2b9447759e795cbe475a0250ece068eb7cee8a26ecc05e8868e28692b4fae6c0`; inherited12 atual `906fdcecb42ffba9d2dbac4b07305999fb39759989e6d47a05f9b2b92b59eba6`. Fingerprint histórico12 de plan/80 preservado revertendo só o hook EM MEMÓRIA, não no source. DoD final continua aberto.
**Evidência histórica do checkpoint 2:** baseline real-orphan falhou (1 failed / 7 skipped); serialização simples passou cwd 15/15 mas socket real chmod 000 revelou `EACCES` indevidamente tratado como stale (`expected false, received true`). Primeira rodada após correção fail-closed: focused 105, full 974 + 3 skipped, build/typecheck passaram; rerun final após teste de timer ainda pendente. Não fechar DoD com esses recibos parciais.

## Contexto

Plan/80 verificou a eleição do broker; seu W0a não atestou o consumidor cwd
singleton dos helpers públicos. `pi-extension/src/session/cwd_lock.ts:101`
expõe `acquireCwdLock(cwd: string, name?: string): Promise<CwdLockResult>` e
executa bind → probe → unlink stale → rebind sem ownership da decisão inteira.
`release(): void` fecha o server. Probe recusado antigo não permite remover um
pathname substituído depois por outro processo.

Evidência controlada Linux/Node26 com socket realmente órfão (owner de teste
morto por SIGKILL): dois processos entregaram o erro REAL `ECONNREFUSED`, foram
suspensos antes da continuação da Promise e retomados em ordem. A e B retornaram
`ok:true`, retendo servers com inodes distintos. Release de A deslocado removeu
o socket de B vivo. O gate apenas adiou callback real; não falsificou resultados.

Contraprova preservada: cinco rodadas naturais de oito processos deram sempre
1 vencedor / 7 recusas. O bug demonstra possibilidade, não frequência natural.
Fonte e fingerprint dos 12 arquivos de plan/80 ficaram intactos no scout.
Callers: `pi-extension/src/index.ts:3054-3068` (cwd/name e sufixos) e
`pi-extension/src/mcp/mesh_server.ts:305,326` (cwd unnamed). Não mudar identidade,
semântica de nomes, pairing, wire, retransmissão ou routing por causa desta falha.

## Estrutura esperada

- Diff mínimo em `pi-extension/src/session/cwd_lock.ts`, regressões de cwd
  em `pi-extension/src/session/cwd_lock.test.ts` ou teste dedicado e fixture
  estritamente necessária em `pi-extension/src/session/__fixtures__/`.
- Reutilizar `acquireElectionLock(sockPath: string, signal?: AbortSignal): Promise<() => void>`
  de `pi-extension/src/session/election_lock.ts`; não criar segundo algoritmo,
  nova dependência, serviço, formato de lock ou alterar a API pública de cwd.
- Caminho Windows named-pipe preservado, sem criar diretório/lock POSIX nele.
- Mudança compartilhada justificada pelo checkpoint 2: expor callback `onFailure`
  opcional em `pi-extension/src/session/leader_election.ts` encaminhando ao callback
  privado já existente; cwd só limpa POSIX em `ECONNREFUSED`/`ENOENT`, nunca em
  `EACCES`, timeout ou erro desconhecido. Sem segundo algoritmo de networking.
  Callers antigos mantêm default; fingerprint de plan/80 torna-se evidência
  histórica se este arquivo mudar, exigindo nova verificação conjunta.
- Relatórios `.orchestration/results/81-cwd-ownership-fix.md` e
  `.orchestration/results/81-cwd-ownership-review.md`. A raiz só edita planos.

## Passos com critério de aceite

### 1. Regressão que distingue o baseline

Converter o protocolo do scout em teste isolado e limitado. Socket órfão real,
processos separados, mesmos cwd/name, successful servers retidos. Scheduler
só controla eventos reais; não fabrica ECONNREFUSED ou sucesso de bind. O teste
não pode depender de uma corrida natural rara nem esperar eternamente que dois
contenders cheguem ao probe depois que o lock serializar esse caminho.

**Aceite:** teste falha no baseline por múltiplos `ok:true`/successor removido e
passa no fix com exatamente 1 sucesso, recusas restantes e endpoint acessível.
Todos os test PIDs, SIGSTOP/SIGCONT, watchdogs, sockets/locks e raízes temporárias
são próprios; resumir/encerrar filhos suspensos em finally. Nunca usar locks reais.

### 2. Ownership seguro no cwd POSIX

Criar diretório de locks como hoje; obter ownership ANTES do primeiro bind/probe
e manter por toda decisão stale/unlink/rebind; liberar em finally. Lock depois
de probe antigo ou apenas em unlink não corrige o defeito. Revisar comentários
que alegavam composição sem race/self-healing. Garantir liberação também em
refusal, erro e bind failure; não usar idade como autorização para roubar lock.

**Aceite:** API/name/room identity/Windows preservados. Revisar release/reacquire:
release idempotente e concorrência com sucessor legítimo não remove seu endpoint.
Validar crash de owner antes/depois de bind e recovery sem lock permanente.
Incerteza de permission/timeout/tipo de arquivo falha fechada; não apagar arquivos,
symlinks ou recursos alheios. Qualquer mudança em helper compartilhado exige
motivação concreta e regressões de plan/80; não refatorar sem necessidade.
Escopo é cooperating repaired cwd contenders em FS POSIX local, não rewrites
externos arbitrários, adversários same-UID ou mixed legacy writers.

### 3. Gates e repetição no cwd do subprojeto

Worker roda regressões cwd/ownership, testes de callers (index/MCP quando
existentes), suíte completa, build e typecheck com deadlines finitos. Repetir
contenção real e release/reacquire; registrar contagens, ambiente e cleanup.
Preservar todo diff herdado e os testes W0/W1/W2/W3; não commitar/stage/reverter.

**Aceite:** focused/full/build/typecheck passam; regressão falha antes e passa
após, vários processos/nomes/cwds funcionam, mapas/handles test-owned limpos.
Node22/Windows/macOS não recebem aceite runtime se não forem executados.

### 4. Revisão independente e fechamento do plano

Revisor em contexto novo sem modificar source confere diff, reproduz a regressão,
repete gates relevantes e registra escopo/limites. Parent confere recibos e que
source aceito corresponde ao checkout atual antes de fechar DoD.

**Aceite:** nenhum blocker in-scope; report canônico, source fingerprint e
limites explícitos. Nenhum teste/build a partir do parent raiz, mesh vivo,
publicação, push, terminal novo ou instalação de runtime sem autorização.

## Fechamento independente — 2026-11-24

Relatório canônico: `.orchestration/results/81-cwd-ownership-review.md` (**FINAL — ACCEPTED**, nenhum blocker). A retomada preservou o mesmo reviewer e reutilizou apenas os seus recibos vinculados ao source fingerprint; não adotou o verdict do writer e não reexecutou suites prontas na retomada.

- `timeout 120s pnpm exec vitest run <8 arquivos focused existentes>`: **106 passed**, 17.06s; callers reais `src/extension.test.ts`, `src/session/mesh_node.test.ts`, `src/mcp/mesh_result.test.ts`: **197 passed / 3 files**, 8.42s. Comandos exatos no relatório; selector inexistente `src/mcp/mesh_server.test.ts` não usado nem contado.
- `timeout 120s pnpm test`: **975 passed + 3 skipped / 978 total / 51 files**, 27.19s; `timeout 120s pnpm build` e `timeout 120s pnpm typecheck`: exit0. Typecheck interrompido pelo controller inicial não conta; recibo fresh posterior exit0 conta. Todos os testes/builds rodaram do cwd Extension.
- Três repetições independentes de `timeout 120s pnpm exec vitest run src/session/cwd_ownership.test.ts -t 'real orphan'`: cada exit0, nove rounds multiprocesso controlados no total, exatamente um owner retido por round. Falha no baseline é evidência histórica scout/writer, não novo baseline executado pelo reviewer. Não extrapolar frequência espontânea.
- Checagem adicional real **ELOOP**: aquisição recusada, mesmo inode/symlink preservado, guard liberado; sem erro fabricado. Regressores timeout/EACCES e crash/release inspecionados e executados nas suites. Guard cobre FIRST bind/probe e libera em finally; cleanup só ECONNREFUSED/ENOENT, sem duplicar algoritmo.
- Parent verificou novamente16 hashes e aggregate: **`2b9447759e795cbe475a0250ece068eb7cee8a26ecc05e8868e28692b4fae6c0`**, todos iguais ao manifest independente. Inherited12 atual `906fdcecb42ffba9d2dbac4b07305999fb39759989e6d47a05f9b2b92b59eba6`; reversão IN MEMORY somente do hook reproduz fingerprint original plan80 `85912458b0867d6aea412e14dfd6ee68cbafc6d7c28bbdb75872cf5f70141536`. Nenhum source revertido; regressões conjuntas confirmam preservação.
- Logs/recibos: `/tmp/p81-review-uXCdtQ` (`focused-bracketed.log`, `callers-bracketed.log`, `full-bracketed.log`, `build-bracketed.log`, `typecheck-fresh.log`, `orphan-{1,2,3}.log`, `unknown.log`, hashes e cleanup JSON). Recursos novos ownership, processos, sockets/guards limpos. Census antes/depois atribuiu34 diretórios cwd novos e vazios dentro das próprias janelas:32 `pi-cwdlock` +2 `pi-sv-cwd`; só esses nomes exatos removidos com `rmdirSync`. Logs/scripts mantidos deliberadamente. Não alegar limpeza global /tmp: nomes históricos legados sem logs não têm ownership global provado; o census amplo868 não é autoridade de remoção.
- Desvio procedural declarado: descoberta inicial read-only de metadata herdou cwd da raiz, corrigida imediatamente; nenhum teste/build de projeto rodou lá. Reviewer não editou source/test/deps/plan/.github, não lançou agentes/serviços/live mesh, não staged/commit/push.

Aceite preserva API/identidades e branch named-pipe por inspeção, **não** certifica execução Windows/Node22/macOS. Limites: participantes cooperativos usando implementação reparada e FS POSIX local; mixed legacy, namespace externo/adversarial, nonlocalFS/PID reuse não cobertos. Nenhuma nova promessa de SLA ou conclusão de LLM. Plan79 continua bloqueado por cliente Cockpit/escopo Infra/CI, sem bypass.

## Definition of Done

- [x] Bug e contraprova natural registrados sem extrapolar frequência/plataforma.
- [x] Regressão multiprocesso determinística falha no baseline e passa na correção.
- [x] Ownership POSIX reutilizado, release/crash/nomes/cwds e named-pipe preservados.
- [x] Focused/full/build/typecheck e cleanup aprovados no cwd Extension (recursos próprios atribuíveis; sem alegação de cleanup global legado).
- [x] Revisão independente aceita; relatório/limites/documentação atualizados.

## Próximos planos / limites

Plan/79 continua bloqueado por cliente Cockpit/escopo Infra/CI; não contornar
via cwd-only Extension. Plan/80 segue entregue no escopo local já verificado.
Medidas Node22/Windows/cross-PC precisam de runtime real, não mocks como SLA.
