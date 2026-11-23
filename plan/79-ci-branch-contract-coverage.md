# Plan 79 — CI da branch de trabalho e cobertura dos contratos compartilhados

**Status**: planejado; diagnóstico verificado em 2026-11-23. Implementação e execução remota ainda pendentes.

## Contexto

Os gates locais dos planos 14, 72–78 existem, mas não basta ter testes verdes:
eles precisam ser publicados e disparar para os arquivos que realmente consomem.
Priorizar esse furo concreto antes de adicionar hub proxy ou outra feature.

Evidência no checkout `clawedu`, HEAD de implementação `caa0f846`:

- `.github/workflows/app-ci.yml`: push em `[main, clawedu]`.
- `.github/workflows/pi-extension-ci.yml`: push só em `[main]`; paths apenas
  `pi-extension/**` e o próprio workflow.
- `.github/workflows/relay-ci.yml`: push só em `[main]`; paths `relay/**`,
  `pi-extension/packages/protocol/schema/**` e o próprio workflow.
- Ambos leem `.orchestration/contracts/fixtures/*.jsonl`, mas nenhum dos dois
  dispara para uma mudança isolada nessa pasta.
- A extensão executa `node tools/protocol-contract-check.mjs` da raiz; uma
  mudança isolada nesse checker também não dispara seu workflow.
- `origin` aponta para `jacobaraujo7/remote_pi`; a branch local não tem upstream.
  `gh auth status` está funcional (não é um bloqueio de autenticação).
- Consulta read-only `gh workflow list --all`: há sete workflows publicados,
  incluindo releases/Cockpit/Copilot, mas não `app-ci`, `pi-extension-ci` nem
  `relay-ci`. `gh run list --branch clawedu --limit 3` retornou vazio.
  Isso não prova que a branch remota inexista; prova apenas o resultado das
  consultas feitas. Não houve push nem disparo remoto nesta sessão.

## Estrutura esperada

Alteração pequena em dois workflows, sem nova action, dependência ou abstração:

| Workflow | Push branches | Paths extras em push e pull_request |
|---|---|---|
| `pi-extension-ci` | `main`, `clawedu` | `.orchestration/contracts/fixtures/**`, `tools/protocol-contract-check.mjs` |
| `relay-ci` | `main`, `clawedu` | `.orchestration/contracts/fixtures/**` |

Preservar os paths atuais, `workflow_dispatch`, working directories,
concurrency/cancel-in-progress, SDKs pinados e comandos de teste.
Não alterar triggers de release `app-v*`/Cockpit, nem publicar release/APK.
`relay-ci` não precisa observar o checker JS: seu gate Rust lê schema e fixtures,
não o script. `app-ci` não precisa disparar para cada fixture do protocolo TS/Rust.

## Passos com critério de aceite

### 1. Publicar o diagnóstico e completar o histórico

- Registrar plan/77 e os vínculos de plan/74 e plan/76 que ficaram fora do commit.
- Corrigir plan/78: `gh` funciona; `origin` existe; teste local de `run:` não
  equivale a uma execução hospedada. O gate de SDK acontece depois do setup
  do Flutter, antes de `pub get`, não antes de qualquer download.

**Aceite**: os documentos estão versionados, sem prometer CI hospedado verde.
Nenhum código de subprojeto muda nessa etapa.

### 2. Executar a mudança dos workflows no contexto de implementação

- Infra/CI é o alvo desta mudança compartilhada. Extension e Relay são os
  donos das suítes e da verificação em seus respectivos cwd.
- Respeitar `AGENTS.md`: a sessão raiz permanece de planejamento. Mudanças em
  `.github/` precisam de uma sessão de implementação com esse escopo autorizado;
  não mandar um worker cwd-only sair de `pi-extension/` ou `relay/` silenciosamente.
- Para workers, resolver os panes por label estável via Cockpit e usar
  `scripts/cockpit-dispatch.sh`; cmux é fallback. Não criar sessões novas,
  trocar transportes ou hardcode tab/surface IDs sem autorização.
- Ambiente verificado novamente (2026-11-23): `cockpit` e `cmux` continuam
  fora do PATH e não há variáveis `COCKPIT_*`/`CMUX_*`, mas o CLI Cockpit existe
  em `/home/moli/.cockpit/server/bin/cockpit`. A consulta read-only ao status
  socket canônico `/home/moli/.cockpit/cockpit-server.sock.status` retornou
  `cockpit: no Cockpit client attached to this host`. O bloqueio atual é o
  cliente desktop não conectado, não a ausência do binário. Nenhum pane foi
  criado e nenhum dispatch ocorreu; não marcar este passo como implementado
  até existir um contexto de implementação acessível.

**Aceite**: diff limitado aos dois workflows e registro de verificação;
branches/paths de push e PR têm as entradas da tabela, sem remover as anteriores.

### 3. Verificar triggers sem depender de um push

Parsear o YAML com parser já disponível; se usar PyYAML YAML 1.1, considerar
que `on` pode ser lido como chave booleana `True`. Testar as duas seções,
`push` e `pull_request`, e conferir a seguinte matriz por correspondência dos
paths (mais a branch para push):

| Mudança isolada | Extension | Relay | App |
|---|---|---|---|
| `pi-extension/src/quota.ts` em `clawedu` | sim | não | não |
| `pi-extension/packages/protocol/schema/remote-pi-protocol.schema.json` | sim | sim | não |
| `.orchestration/contracts/fixtures/room_meta_updated_quota_trend.jsonl` | sim | sim | não |
| `tools/protocol-contract-check.mjs` | sim | não | não |
| `relay/src/rooms.rs` | não | sim | não |
| `app/lib/l10n/app_zh.arb` | não | não | sim |
| `plan/79-ci-branch-contract-coverage.md` | não | não | não |

Repetir casos relevantes para `main`; push em uma branch fora da lista não deve
ativar esses workflows automaticamente. PR não tem restrição nova de branches.
Uma simulação local valida os filtros declarados, não substitui o scheduler GitHub.

**Aceite**: matriz conferida; gate de contrato da extensão e `cargo test --locked`
executados pelos respectivos workers, com comandos/resultado registrados.
Não rodar builds/testes dos subprojetos a partir da sessão raiz.

### 4. Publicar e confirmar CI real somente com autorização

- Confirmar destino e acesso de escrita antes de qualquer push: `origin` é o
  repositório acima, não assumir que existe fork pessoal ou upstream de `clawedu`.
- Após autorização, publicar a branch/workflows no destino acordado e observar
  os runs associados ao SHA correto. Se os paths do commit não dispararem o
  workflow, usar `workflow_dispatch --ref clawedu` depois de sua publicação.
  Workflows despacháveis precisam estar publicados no default branch; não
  supor que um arquivo apenas local ou numa branch nova já possa ser disparado.
- Coletar URL, head SHA, evento, conclusão e steps dos três workflows; usar
  `gh run view <id> --log-failed` quando houver falha. Corrigir no worker dono,
  respeitando cwd. Não fazer tag/release para tentar acionar CI.

**Aceite**: `app-ci`, `pi-extension-ci` e `relay-ci` passaram no runner hospedado
para o código publicado; documentação distingue claramente essa evidência das
execuções locais históricas (app 574 testes; extensão 910 passed/3 skipped).

## Registro de validação local (2026-11-23)

Diagnóstico realizado sobre os workflows do código de `48472223`, sem alterar
nenhum YAML, executar suítes de subprojetos ou acessar o scheduler por push.

- Parser: PyYAML `6.0.3`, `BaseLoader` (preserva a chave literal `on`).
- Matriz expandida: **66 cenários** = 11 paths × 2 eventos × 3 branches.
  Além dos sete paths acima, inclui mudança isolada em `site/` e nos três
  arquivos de workflow. Branches: `main`, `clawedu`, `plan79-not-tracked`;
  em `pull_request`, a branch é a **base/alvo**, não a origem do PR.
- **YAML atual: 51/66** correspondem ao alvo; **15 cenários com lacunas**.
  As causas são as três omissões já descritas: push em `clawedu`, fixtures
  compartilhados e checker JS da extensão. São 15 cenários, não 15 bugs distintos.
- **Candidato exclusivamente em memória: 66/66**, zero lacunas, acrescentando
  apenas os filtros da tabela. Nenhum workflow foi escrito no disco.
- SHA-256 antes/depois confirmou os três arquivos de workflow inalterados.
  Comparação estrutural confirmou que jobs, SDKs, concurrency, dispatch e
  demais configurações não mudaram no candidato.
- O matcher deliberadamente aceita somente os padrões presentes nestes YAMLs:
  paths literais e prefixos literais `diretorio/**`. Sintaxe não suportada
  gera erro; não é uma implementação geral dos globs do GitHub.

Artefatos temporários da investigação (não ferramentas versionadas):
`/tmp/rp-plan79-trigger-audit.py` e `/tmp/rp-plan79-trigger-audit.json`.
Reexecução local enquanto esses artefatos existirem:

```bash
python3 /tmp/rp-plan79-trigger-audit.py
```

Consulta de transporte que produziu o diagnóstico acima (somente leitura):

```bash
COCKPIT_STATUS_SOCK=/home/moli/.cockpit/cockpit-server.sock.status \
  /home/moli/.cockpit/server/bin/cockpit list-tabs --json
```

Este resultado valida a proposta de filtros, **não** a implementação, o runner
hospedado, ações/permissões ou as suítes de Extension/Relay. O aceite do passo 3
permanece pendente até os workflows serem implementados e verificados pelos donos.

## Definition of Done

- [x] Plan/77 e vínculos plan/74/76 versionados; plan/78 sem afirmações inválidas.
- [ ] Dois workflows cobrem `main` e `clawedu` sem alterar release triggers.
- [ ] Fixtures compartilhados acionam Extension e Relay; checker JS aciona Extension.
- [ ] Matriz de branch/path validada localmente e suítes verificadas pelos donos.
- [ ] Destino de publicação e push/disparo remoto explicitamente autorizados.
- [ ] Três runs hospedados verdes, com URLs e SHAs registrados.

## Próximos planos

- Conectar fonte real z play só com dados/configuração do usuário; não retomar
  sondagem de credenciais ou a cadência que disparou o cooldown `3012`.
- Hub `/admin/api` como candidato separado, após fechar CI e seu modelo de acesso.
- Nenhuma mudança de arquitetura de quota, wire trend, pareamento ou crypto
  faz parte deste plano.
