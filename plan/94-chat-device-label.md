# Plan 94 — Apelido local nas mensagens do App

## Contexto

No [Plan 93](93-mobile-message-delivery.md), o Android lê o nome do sistema para o rótulo em mensagens enviadas deste App. Em um aparelho o nome é `ONLINE`, que pode parecer um estado de conexão. O usuário quer personalizar apenas esse rótulo, sem alterar o nome do aparelho. Não é renomear o pareamento, o Pi, a sessão nem o status de conexão.

## Estrutura esperada

App → Configurações → Exibição → **Nome nas mensagens**. Edição por diálogo, com opção explícita **Usar nome do dispositivo**. Persistir um apelido opcional nas preferências locais já existentes. Prioridade na bolha: apelido → nome nativo → fallback localizado do Plan 93. Não adicionar dependências, serviço, campo em mensagens ou protocolo.

## Passos com critérios de aceite

1. Em `app/lib/data/preferences/preferences.dart`, adicionar a preferência opcional seguindo o padrão existente. Remover espaços nas pontas; vazio ou restauração limpa a preferência. O valor sobrevive ao reinício da instalação atual; cancelar não grava.
2. Em `app/lib/ui/settings/settings_page.dart`, adicionar a opção à seção Exibição, com rótulo, resumo e ações traduzidos pelos ARBs existentes. Mostrar que só altera o nome nas mensagens enviadas deste App. Não tocar no nome do sistema, no registro do par, nem em permissões.
3. Em `app/lib/ui/chat/widgets/message_bubble.dart`, sobrepor o apelido ao `DeviceDisplayName` apenas para `localOrigin`, usando o notifier de preferências para que bolhas locais existentes e novas atualizem sem reiniciar ou alterar o histórico. Nomes longos não escondem `HH:mm`; mensagens do terminal, Pi e outras origens ficam iguais. Não mudar `DeviceDisplayName`, Relay, Extension, sincronização ou data local de mensagem.
4. Verificar com testes focados de persistência/limpeza, gravação/cancelamento no diálogo e bolhas: apelido, nome do sistema, fallback, hora e origem. Rodar análise e suíte do App e distinguir falhas anteriores de regressões. Aceite manual em build de teste: `ONLINE · 07:43` → `荣耀手机 · 07:43` → `ONLINE · 07:43`, com o nome Android permanecendo `ONLINE`; usar atualização in-place, somente após autorização e conferência do certificado.

## Definition of Done

- [x] É possível salvar, cancelar e limpar um apelido local em Configurações → Exibição (teste de widget).
- [x] As bolhas locais existentes e novas mudam de rótulo ao vivo, sem editar mensagem ou hora; as demais origens não usam o apelido (testes de widget).
- [ ] A preferência persiste após reinício, limpar restaura o fallback, e o nome do Android e o pareamento continuam intactos.
- [ ] Testes, análise e evidência de aceite documentados, separando build de teste de rollout.

## Evidência de verificação — 2026-11-27

- `app/.dart_tool/plan94/focused.log`: 27 testes focados passaram (preferências, Exibição e bolhas). Os testes gravam e recarregam `荣耀手机`, verificam cancelamento/restauração e troca ao vivo do rótulo com horário preservado.
- `app/.dart_tool/plan94/test-rerun.log`: 604 testes passaram na repetição completa. `app/.dart_tool/plan94/analyze.normalized` é idêntico a `app/.dart_tool/plan94/baseline/analyze.normalized`; a análise não ficou limpa, mas não houve diferença no diagnóstico normalizado.
- Após a reinicialização do host, em 2026-11-27 às 08:42 (+08), o APK de teste `app/build/app/outputs/flutter-apk/app-debug.apk` foi instalado com `adb install -r` no Android pareado (`192.168.31.237:39309`), sem desinstalar ou limpar dados. Pacote `work.jacobmoura.remotepi`, versão `1.2.11` (`19`), mesmo certificado do APK anterior. SHA-256 verificado também no `base.apk` instalado: `ba29ed019c3df8f309216b554e64eba7c3daf2d79bbdd326965751f85bbd0a45`.
- `am start -W`: `Status: ok`; `MainActivity` em primeiro plano. `firstInstallTime` e `dataDir` iguais aos anteriores; `settings get global device_name` retornou `ONLINE` antes e depois. Backup do APK anterior, recibos e hashes: `/home/moli/.cache/remote-pi-plan94-install/`.
- Este é um APK de teste, não um rollout público. O ciclo manual no aparelho de trocar o apelido, reiniciar, restaurar e conferir a bolha/pairing não foi executado; nenhum apelido nem registro de pareamento foi alterado durante a instalação.

## Próximos planos

Nenhum. Reenvio confiável e distribuição pública não fazem parte deste plano.
