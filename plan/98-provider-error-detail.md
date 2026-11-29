# Plano 98 — Detalhe sanitizado do erro de provedor no chat

## Contexto

Usuário (m00716) recebeu no upstream:

`Error: agentrouter-GH API error (422): {"message":"session-id has been removed; use x-session-id","type":"invalid_request_error","param":"","code":null}`

O celular mostrou apenas “服务提供方未能完成此次回复。你可以在准备好后手动重新发送消息。” O Plano 97 já separa `provider_error` de `internal_error`/desconhecido, mas persiste somente o código seguro e **não** copia a mensagem de diagnóstico. O usuário pediu para exibir tipo, status e motivo (sanitizado) em vez de ficar só na linha genérica.

Manter Plano 96 (cores) e Plano 97 (atribuição). Sem reenvio automático.

## Escopo (App apenas)

1. Somente para `MessageFailureCode.providerError` (e restrição de conteúdo pode continuar sem detalhe extra), extrair da `ErrorMessage.message` **em memória** um detalhe estruturado:
   - `status`: primeiro código HTTP 400–599 em padrões como `API error (422)` ou `status 422`.
   - `type`: campo JSON `type` se for string curta (ex. `invalid_request_error`).
   - `reason`: campo JSON `message` se for string (ex. `session-id has been removed; use x-session-id`).
   - Formato de exibição: `422 invalid_request_error — session-id has been removed; use x-session-id` (apenas as partes presentes).
2. Sanitização obrigatória:
   - Parse JSON estrito do objeto; ignorar `param`, `code`, URLs, IDs de requisição, stack, conteúdo do usuário.
   - Um campo JSON `message` não é seguro por si só: pode conter credenciais, URL com query, ID, stack ou eco do prompt. Limitar o tamanho de entrada antes do parse, emitir motivos reconhecidamente seguros (o exemplo de migração de cabeçalho obrigatoriamente) e omitir a razão ambígua, mantendo status/tipo seguros. Não transformar a razão livre em registro seguro apenas truncando-a. Motivo exibido até 240 caracteres, sem controles. Aplicar a mesma fronteira de confiança ao hidratar `failure_detail`. Testar segredo dentro de `message`, não só nos campos irmãos.
   - Se não der parse, **não** despejar texto livre do vendor; deixar só o código do Plano 97.
   - `internal_error` e código desconhecido: sem detalhe.
3. Persistir o detalhe sanitizado (não a mensagem bruta) para sobreviver a reabertura:
   - `MessageRecord.failureDetail` (`String?`), `copyWith`, `toJson` (`failure_detail`), hidratação.
   - `AssistantMsg.failureDetail` e projeção no sync.
4. UI em `message_bubble.dart`: linha de detalhe no aviso vermelho de provedor, além do código; título localizado e semântica do Plano 96/97 inalterados. Técnico pode seguir `ExcludeSemantics` como o código.
5. Sem novo transporte, sem mudar `agent_done`, dedup de aviso, escopo de turno, cancelamento, botões Copy/resend. Histórico sem `failure_detail` mantém o visual atual. Sem migração retroativa, sem APK/install/commit.

## Passos e critérios de aceite

1. RED: fixture do erro 422 acima classifica `provider_error` e renderiza status/tipo/motivo; hoje só tem título genérico + `provider_error`.
2. GREEN: mesmo caminho do Plano 97 (`ErrorMessage` correlacionado). Testes: 422 JSON completo; JSON sem `message`; não-JSON; motivo longo; `internal_error` com texto de vendor **não** ganha detalhe; reabertura/Hive; turno atrasado; legacy sem detalhe; zh/en 375 dp claro/escuro; ausência de `param`/JSON bruto no registro e na UI.
3. `flutter gen-l10n` só se novo texto localizado for realmente necessário (preferir não traduzir motivo do vendor). Reusar existente.

## DoD

- [x] Erro 422 do usuário mostra `422 invalid_request_error` e o motivo `session-id has been removed; use x-session-id`, não só a linha genérica.
- [x] Mensagem bruta, `param`, IDs e stack não são persistidos nem renderizados; `internal_error` continua neutro. Apenas esse motivo de migração de cabeçalho está na allowlist; outros motivos são omitidos.
- [x] Reabertura mantém o detalhe; histórico legado inalterado; cores/ações do Plano 96/97 preservadas.
- [x] Testes focados + delta de analyze documentados em `../.orchestration/results/98-provider-error-detail.md`.

Status: done 2026-11-27 12:19. Focused 5 passed; regressão 140 passed (1 fail pré-existente `relay working=false…`). Evidência: `app/.dart_tool/plan98/`. Sem APK/install/commit; SDK ao vivo não exercitado — se o emissor mandar só `Provider error`, o App mantém o título do Plano 97.

## Limits

Sem provedor ao vivo, sem aparelho, sem build/install. Se o SDK não entregar a string do 422 como `errorMessage`, documentar o limite e manter o teste de unidade com fixture.
