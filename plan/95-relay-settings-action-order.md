# Plan 95 — Ordem das ações de relay no App

## Contexto

Na seção Relay, a ordem visual confirmada é **保存 → 恢复默认中继 → LAN → NET → NETV6**. Hoje `app/lib/ui/settings/settings_page.dart` já põe Salvar antes de Restaurar padrão, mas `_chipEntries` segue a ordem do histórico. Três ou menos entradas entram no `Wrap` das ações; com mais entradas, os chips passam a um bloco separado.

## Estrutura esperada

Somente App, na seção Relay de Configurações. Salvar e Restaurar padrão aparecem antes dos chips. Entre as entradas já cadastradas, exibir `LAN`, `NET`, `NETV6` nessa ordem, independentemente da ordem de cadastro; os demais chips vêm depois, mantendo a ordem relativa. Reconhecer o rótulo legado `NETv6` sem migrar dados. Em telas estreitas pode quebrar linha, mantendo a sequência visual.

## Passos com critérios de aceite

1. Ajustar apenas a composição e a ordem de apresentação em `app/lib/ui/settings/settings_page.dart`; aproveitar o `Wrap` e os rótulos já existentes. Não recriar chips apagados ou ausentes, nem alterar URLs, histórico persistido, prioridades de conexão/fallback ou handlers de toque/pressão longa.
2. Estender `app/test/ui/settings/settings_page_test.dart`: popular o histórico fora de ordem, incluindo `NETv6` e um chip extra, e verificar a sequência acima e o chip extra depois. Cobrir também a quebra de linha em largura estreita e a ausência de entradas não cadastradas. Rodar o teste de widget pelo pane App.

## Ajuste após inspeção no Honor

Na tela de largura lógica aproximada de 375 dp, a inspeção encontrou `保存 → 恢复默认中继 → LAN → LAN → NET`, com `NETV6` na linha seguinte. O histórico é identificado por URL e aceita aliases iguais; o `Wrap` deve mostrar no máximo um atalho `LAN`. Preferir a entrada LAN predefinida se estiver no grupo `LAN`, senão a primeira já cadastrada; não criar uma entrada ausente nem excluir o outro URL. A lista do histórico, o fallback e os handlers não mudam. Invalidar o caso de duplicidade em um teste e verificar que, a 375 dp com a interface em chinês e texto padrão, os cinco itens principais cabem na mesma linha; a tela estreita ainda pode quebrar a linha.

- [x] Regressão para LAN duplicado, ordem e largura lógica do Honor: RED encontrou dois chips; GREEN confirmou um só `LAN`, a escolha da URL predefinida, os cinco itens principais na mesma linha a 375 dp em chinês e a quebra a 280 dp. Histórico e conexão inalterados; 14 testes focados passaram. Relatório: `.orchestration/results/95-single-lan.md`.
- APK de atualização assinado com o certificado original: `app/build/app/outputs/flutter-apk/app-debug-single-lan-update.apk`, SHA-256 `ae30fcb993cc8406c5cf762b29040de3d03f8c7ea255351e2c6a5dda92e3c697`.

## Definition of Done

- [x] A ordem visual é Salvar, Restaurar padrão, LAN, NET, NETV6, seguida das demais entradas, inclusive com quebra de linha.
- [x] Teste de widget passa; armazenamento e comportamento de conexão não mudam.

## Evidência de verificação — 2026-11-27

- `app/.dart_tool/plan95/widget-red.log`: o novo teste falhou antes da correção (LAN fora da linha esperada a 800 px). `app/.dart_tool/plan95/widget-final.log`: 2 testes passaram; ordem visual a 800 e 280 px, histórico preservado e chip removido não recriado.
- `app/.dart_tool/plan95/full-suite.log`: 602 passaram, 3 falharam. As mesmas três falhas de mesh/sync aparecem no log anterior `app/.dart_tool/plan94/test.log`; na repetição filtrada, uma passou e duas ainda falharam. `app/.dart_tool/plan95/analyze.log`: apenas o aviso pré-existente de depreciação do import Material.
- Implementação: `.orchestration/results/95-relay-settings-action-order.md`.
- Build Android Debug concluído: `app/build/app/outputs/flutter-apk/app-debug.apk`, versão `1.2.11` (19), SHA-256 `603db7b1ede5c41b922db5da10132dbdd7cf2076cb3d5114da5d9803682815da`. Integridade e assinatura verificadas. Resultado: `.orchestration/results/95-android-debug-build.md`.
- O APK inicial usa outro certificado. Para atualização, use `app/build/app/outputs/flutter-apk/app-debug-update.apk`, versão `1.2.11` (19), SHA-256 `498dcfd8052b6a30317a90749eff66ae436c81fb362b578818da51ae637c3eff`. O único certificado coincide exatamente com o APK instalado no Plano 94, e as 550 entradas de conteúdo mantêm os mesmos hashes do build inicial. Resultado: `.orchestration/results/95-android-original-signature.md`.
- Instalação por atualização no aparelho Android concluída em 2026-11-27 09:43:19 (+08), sem desinstalar nem limpar dados. `adb install -r` aguardou a confirmação padrão do instalador do sistema; após confirmar, a sessão `1135763568` registrou `Session installed` e o `base.apk` instalado apresentou o SHA-256 do APK de atualização. `appId`, diretório de dados, horário da primeira instalação e nome do dispositivo não mudaram. `MainActivity` abriu com `Status: ok` e ficou em primeiro plano. Registros: `/home/moli/.cache/remote-pi-plan95/install-RNktA7YG/`.

- A atualização com apenas um `LAN` foi instalada por `adb install -r` no Honor em 2026-11-27 10:00:59 (+08), sessão `869294491`. O SHA-256 do `base.apk` instalado coincide com `app-debug-single-lan-update.apk`; `appId`, diretório de dados e primeira instalação não mudaram. `MainActivity`: `Status: ok`. Registros: `/home/moli/.cache/remote-pi-plan95/lan-dedup-Iq1T4y/`.
- Validação no Honor concluída em Configurações: exatamente um botão por rótulo, da esquerda para a direita `保存 → 恢复默认中继 → LAN → NET → NETV6`; os cinco compartilham o intervalo vertical y=776–878 px. Evidência de acessibilidade: `/home/moli/.cache/remote-pi-plan95/lan-dedup-Iq1T4y/mobile-layout-verified-2UTalo.log`. Somente navegação; nenhum destino alterado.

## Próximos planos

- Diagnóstico após atualização: o seletor da Home (`app/lib/ui/home/home_page.dart`, `_showRelaySheet`) ainda usa o histórico inteiro via `HomeViewModel.relayEntries`; a regra visual de Configurações não alcança esse fluxo. Não é evidência de falha na persistência ou reconexão. Uma correção deve reaproveitar a mesma projeção visual sem alterar o histórico, os destinos ou o fallback.
