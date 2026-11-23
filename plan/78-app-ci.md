# Plan 78 — CI do app (Flutter) e o furo que ele fecha

**Status**: landed (2026-11-23)

## Why

Até agora o `app/` não tinha CI nenhum. Só existia `.github/workflows/app-release.yml`
— e ele nunca rodou, porque dispara em tags `app-v*` e o repo **não tem nenhuma tag**
(`git tag --list 'app-v*'` → vazio).

Consequência concreta encontrada ao escrever este plano:

```
.github/workflows/app-release.yml:  FLUTTER_VERSION: "3.44.4"
app/pubspec.lock (sdks:):            flutter: ">=3.47.0"
```

O job de release estava pinado **abaixo do piso do próprio lockfile**. `flutter pub
get` falharia na resolução, mas ninguém nunca viu porque o workflow nunca foi
executado. Um build local com Flutter 3.50.0 funcionava, então o repo *parecia*
saudável.

Além disso o `app/` tem um artefato gerado versionado (`lib/l10n/app_localizations*.dart`,
saído de `lib/l10n/*.arb`). Editar um `.arb` e esquecer `flutter gen-l10n` compila
normalmente e mostra strings velhas — nada no repo reclamava.

## Non-goals

- Não mexe em `app-release.yml` além do bump de versão do Flutter.
- Não introduz `dart format` como gate: o repo nunca foi formatado com ele e o
  diff seria de milhares de linhas.
- Não trata os ~83 `info` do analyzer (material.dart deprecado, doc comments).
  Eles não derrubam o job, mas continuam visíveis.

## Design

Workflow novo `.github/workflows/app-ci.yml`, disparado por `push` em
`main`/`clawedu` e por `pull_request`, filtrando por `paths: ["app/**"]`.

Quatro gates, na ordem em que falham mais barato:

1. **Piso de SDK** — lê `sdks:` do `app/pubspec.lock`, compara com
   `env.FLUTTER_VERSION` e falha antes de baixar qualquer coisa. É o gate que
   teria pego o bug do `app-release.yml`.
2. **`flutter gen-l10n` + diff vazio em `lib/l10n`** — regenera e exige
   `git diff --exit-code`. Quem editar `.arb` sem regenerar quebra aqui.
3. **`flutter analyze --no-fatal-infos`** — error e warning são fatais, `info`
   não. Sem `--no-fatal-infos` os 83 infos fariam o job falhar sempre.
4. **`flutter test`** — suíte completa (574 testes hoje), incluindo os 9 casos
   de quota l10n do plan/77.

`PUB_HOSTED_URL=https://pub.flutter-io.cn` fica fixado no `env` do workflow
porque o `pubspec.lock` foi resolvido contra esse mirror (137 de 137 entradas):
sem isso o CI trataria os pacotes como fonte diferente e tentaria re-resolver.

## Steps

- [x] `app-ci.yml` com os quatro gates
- [x] `app-release.yml`: `FLUTTER_VERSION 3.44.4 → 3.50.0` + comentário do piso
- [x] Extrair cada `run:` do YAML com `yaml.safe_load` e executar localmente
      (não confiar em "o YAML parece certo")
- [x] Provar que o gate de l10n **falha de verdade**: editar
      `quotaWindowMonth` em `app_zh.arb` sem regenerar → `::error::lib/l10n está
      desatualizado` + exit 1; restaurar e confirmar diff limpo
- [x] Provar que o gate de piso falha: `FLUTTER_VERSION=3.44.4 python3` → exit 1
      (`CI (3, 44, 4) < piso (3, 47, 0)`), `3.50.0` → exit 0

## Acceptance

- `app-ci.yml` é YAML válido e todo `run:` extraído roda localmente com exit 0.
- Gate de l10n falha quando o gerado está defasado (verificado por mutação,
  não só por leitura).
- Gate de piso falha com `3.44.4` e passa com `3.50.0`.
- `flutter analyze --no-fatal-infos` → exit 0 (83 infos, 0 error/warning).
- `flutter test` → 574 passed / 0 failed.

## Notes / gotchas

- **A única verificação real é rodar o `run:` extraído.** Escrever um workflow
  e não executá-lo é exatamente como o `app-release.yml` ficou quebrado por
  meses. `yaml.safe_load` + `bash <arquivo>` reproduz o step sem GitHub.
- `flutter analyze` sai com código 1 quando há qualquer issue, **mesmo que
  todas sejam `info`** — daí `--no-fatal-infos`. Sem a flag, `EXIT=1` e
  `83 issues found`.
- O gate de l10n usa `git diff --exit-code`; funciona porque os arquivos
  gerados estão versionados (decisão do plan/77 para permitir checkout sem
  toolchain Flutter).
- `actions/checkout@v4` deixa o repo em detached HEAD em `pull_request`;
  `git diff` sem `--cached` continua correto porque compara working tree com
  index.

## Next

- Rodar `app-ci` de verdade: precisa de um push (o repo não tem remote para
  `clawedu` e o `gh` está inacessível daqui).
- Hub `/admin/api` quota proxy (continua sem começar).