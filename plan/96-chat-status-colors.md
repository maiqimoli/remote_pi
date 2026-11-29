# Plano 96 — Estados visuais no chat móvel

## Contexto

O usuário pediu distinguir visualmente conclusão, erro e execução no chat, sem redesenhar a conversa. Reutilizar a paleta semântica de `AppColors` e os sinais dos planos 32, 83 e 93.

## Estrutura esperada

- **Verde + check**: conclusão comprovada, como resultado `ToolEventStatus.completed`. Para texto de resposta, só rotular conclusão da rodada se a UI já tiver um sinal inequívoco; texto comum e segmentos finalizados antes de ferramenta permanecem neutros. `agent_done` é emitido em `agent_end`, inclusive após erro, e não é atestado de sucesso isolado.
- **Vermelho + ícone + mensagem**: falha explícita; realçar o bloco de aviso com contorno/fundo em vez de pintar texto todo. Falhas de envio mantêm suas ações e semântica; restrição de conteúdo mantém a mensagem própria. Não mudar classificação de erros aqui.
- **Azul + ícone/texto de execução**: usar `ChatViewModel.isWorking` para todo o turno, inclusive sem tokens; realçar a área de apresentação do stream sem adicionar animação contínua. Reutilizar o indicador da AppBar se suficiente como rótulo; não duplicar anúncios acessíveis.
- Aprovação pendente, cancelamento, offline/reconexão, resultado incerto e raciocínio mantêm suas distinções. Não alterar estado, persistência, protocolo, histórico, Markdown, cópia, ações, pareamento ou fluxo de retry.

## Passos e critérios de aceite — App

1. Aplicar os estados a cartões/avisos, com contorno/acento e preenchimento discreto; texto e Markdown usam cores de leitura do tema. Localizar rótulos usando chaves existentes. Layout segue adaptável e sem depender apenas de cor.
2. Testar: erro vermelho sem simular sucesso, execução azul inclusive antes do primeiro token e desaparecimento ao parar, confirmação verde na conclusão explícita, e nenhuma conclusão em cancelamento, offline, ou segmento sem prova. Verificar temas claro/escuro e largura de 375 dp sem overflow. Preservar controles e textos existentes.
3. Rodar testes focados do chat e análise do código tocado; registrar teste, limites e arquivos no resultado da orquestração. Sem APK ou instalação nesta etapa.

## DoD

- [x] Estados distinguíveis no chat, inclusive sem depender de cor: execução azul com indicador, falha explícita vermelha com aviso localizado, ferramenta concluída/compactação registrada em verde com check. Fragmentos normais/interrompidos não ganham marca de sucesso.
- [x] Regressões focadas e verificação dos temas registradas: 53 testes passaram (375 dp, claro/escuro); análise dos nove arquivos repete somente os 11 infos do baseline. Evidência: `.orchestration/results/96-chat-status-colors.md` e `app/.dart_tool/plan96/`.

Não executados: suíte completa, aparelho físico, transições com provedor ao vivo, build e instalação. A atribuição incorreta de `internal_error` é separada: [Plano 97](97-chat-error-attribution.md).

## Próximos planos

O seletor da Home e a classificação de falhas do plano 95 são assuntos separados; não alterar aqui.
