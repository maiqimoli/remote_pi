# Plano 97 — Atribuição correta de falhas no chat

## Contexto

O App trata quase todo `ErrorMessage` como `MessageFailure.providerError` (`app/lib/data/sync/sync_service.dart:790-831`), por isso falhas internas aparecem como “服务提供方未能完成此次回复”. `pi-extension/src/index.ts:2556-2562` emite `provider_error` para uma falha reportada pelo assistente; `internal_error` é compartilhado por rejeições de mensagem e falhas de cancelamento/controle (por exemplo, `pi-extension/src/index.ts:791-797,1055-1064,4792-4807,4884-4888`). Esse código por si só não comprova se o texto chegou ao provedor. O incidente de 10:02 não é reclassificável sem o código original.

## Estrutura esperada

App apenas, após o Plano 96 para evitar sobreposição em `message_bubble.dart`. Mapear `provider_error` para o aviso existente; manter tratamento de conteúdo restrito e de `unknown_peer`; demais erros mostram aviso neutro localizado (sem afirmar que o modelo falhou ou que a mensagem não foi enviada). Guardar código diagnóstico canônico quando conhecido (pelo menos `internal_error` e `provider_error`), associado ao mesmo aviso, persistido e acessível no detalhe do aviso. Para código desconhecido, usar marcador fixo ou omitir. Não copiar mensagem bruta, IDs de requisição, JSON, stack traces ou conteúdo do usuário para histórico/log. Não inferir causa por texto livre adicional. Histórico antigo sem código mantém a apresentação legada; não há migração retroativa.

## Passos com critérios de aceite

1. Reproduzir com `internal_error` correlacionado: hoje o aviso tem texto de erro de provedor. Demonstrar RED com teste de sincronização ou widget.
2. Classificar no caminho existente de `ErrorMessage`, sem novo transporte, novo tratamento global nem alteração de `agent_done`, identidade/dedup do aviso, escopo do turno ou cancelamento. Manter as ações existentes; sem reenvio automático. Manter o estilo de erro do Plano 96.
3. Verificar `provider_error`, restrição, `internal_error`, código desconhecido e mensagem bruta sensível. Incluir serialização com/sem código registrado, reabertura sem perder a classificação e erro atrasado que não interfere em outro turno. Validar texto/render do aviso neutro e ausência de payload sensível na interface e nos registros serializados. Usar a geração de l10n já existente do App.

## Definition of Done

- [x] Erros internos/desconhecidos não são apresentados como falha do modelo; falhas reais e restrições seguem reconhecidas.
- [x] Código conhecido recuperável sem persistência de dados brutos e sem quebrar histórico legado.
- [x] Testes focados e análise do delta documentados, com escopo de turno, dedup e controles anteriores preservados.

Status: done em 2026-11-27 10:45. Focused 136 passed (um fail pré-existente `relay working=false clears stale active-chat local working state` reproduzido isolado). Evidência: `.orchestration/results/97-chat-error-attribution.md` e `app/.dart_tool/plan97/`. Sem APK/install; provedor ao vivo não testado.

Acompanhamento do pedido do usuário (m00716): além do código seguro, exibir tipo/status/motivo sanitizado do upstream (exemplo 422 `session-id has been removed; use x-session-id`). Escopo em [Plano 98](98-provider-error-detail.md).

## Próximos planos

Só se for necessário distinguir ‘antes de entregar ao agente’ ou ‘rejeição ainda na fila’: introduzir sinal estruturado no emissor, sem heurística de texto livre; `internal_error` antigo permanece neutro. Nenhum build, install, mudança de protocolo ou deploy neste plano.
