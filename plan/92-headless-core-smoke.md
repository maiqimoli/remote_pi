# Plan 92 — Smoke do Remote Pi sem desktop

## Contexto

O fluxo principal é **Remote Pi App ↔ Relay ↔ extensão no terminal Pi**. O host Pi pode ser um servidor acessado só por SSH. Cockpit e cmux são ferramentas opcionais de desktop/desenvolvimento, não requisitos de instalação, pareamento, operação ou recuperação do produto. A evidência local do [Plan 80](80-mesh-stability-interaction-latency.md) não substitui o aceite ponta a ponta com um telefone real.

Este plano reaproveita o roundtrip manual do [Plan 06](06-rollback-e2e.md) e acrescenta duas condições explícitas: host Pi sem desktop e telefone sem rota direta até o host Pi. Ele não altera as [decisões de pareamento](00-decisions.md) nem desabilita o fallback/atalho LAN do [Plan 72](72-lan-direct-transport.md).

## Estrutura esperada

Uma execução manual repetível, com um host Linux isolado de teste (Pi iniciado por shell/SSH), um Relay HTTPS/WSS autorizado e um telefone real usando o app existente. Usar somente a configuração e os comandos já documentados no [Pi extension](../pi-extension/README.md) e no [Relay](../relay/README.md). Sem código novo, runner, serviço, protocolo, tela ou integração com Cockpit. Não mexer em sessões, credenciais ou builds de produção para preparar o smoke.

## Passos e critérios de aceite

1. **Preparar a topologia.** Escolher um host sem sessão gráfica e sem Cockpit; iniciar Pi pelo terminal em um perfil isolado com a extensão e um modelo de teste já configurado. Usar Relay de teste com TLS válido. Conferir `curl --fail --silent --show-error "$RELAY_HTTPS_URL/health"` (`RELAY_HTTPS_URL` sem barra final), `/remote-pi config` e `/remote-pi relay status`. Usar o telefone em rede separada (por exemplo, dados móveis com Wi-Fi/VPN desligados, host Pi sem endereço público de entrada). Registrar versões/revisões, SO, topologia e como se excluiu a rota direta. **Aceite:** Pi não usa GUI/Cockpit e Relay está alcançável; `GET /health` sozinho não comprova WebSocket, pareamento nem roteamento.
2. **Parear e completar um turno.** Rodar `/remote-pi pair` no Pi e concluir no app com o QR do terminal ou a URI de pareamento. Enviar pelo app um prompt curto pedindo para repetir um marcador único daquela execução. Observar entrada e saída no terminal e o mesmo resultado no app. **Aceite:** uma sessão visível, um envio, uma resposta final correspondente, sem bypass de TLS/pareamento, sem rota LAN e sem intervenção no terminal entre envio e resposta.
3. **Recuperar o app após perda de rede.** Manter Pi e Relay ativos, cortar a rede apenas do telefone até o app detectar desconexão e religá-la. Reabrir a mesma sessão se necessário, sem refazer pareamento; comparar o histórico com o turno anterior e enviar um segundo marcador. **Aceite:** o primeiro turno permanece visível uma vez, o segundo completa e o app não fica preso em estado desconectado nem declara sucesso sem resposta final. Anotar os tempos observados, sem confundir tempo de reconexão com tempo de inferência.
4. **Recuperar após reiniciar o Pi.** Encerrar Pi normalmente e verificar a indicação de indisponibilidade no app; reiniciar com a mesma identidade, configuração e sessão de teste pelo terminal. Enviar um terceiro marcador após reconectar. **Aceite:** o destino volta a funcionar sem novo pareamento, sem sessão duplicada visível nem erro de ownership/lock. Não exigir remoção de todo arquivo de socket/lock: o critério é não deixar recurso órfão que impeça reinício nem destino fantasma utilizável. Ao sair, remover apenas o pareamento e o ambiente criados para o teste.

## Definition of Done

- [ ] Pré-condições registradas: Linux sem GUI/Cockpit, Relay HTTPS, telefone real sem rota direta para o Pi, versões de todos os componentes.
- [ ] Primeiro pareamento e turno `App → Relay → Pi → Relay → App` com evidência dos dois lados.
- [ ] Perda e volta da rede móvel sem novo pareamento nem duplicação do turno anterior.
- [ ] Parada e reinício normal do Pi no mesmo perfil sem nova sessão duplicada ou destino fantasma.
- [ ] Resultado por passo (`PASS`, `FAIL` ou `BLOCKED`) com tempos, causa observada e caminhos de evidências sanitizadas. Não registrar QR, URI de pareamento, tokens, chaves ou conteúdo de conversas reais. Testes unitários, um probe de saúde ou um mock não contam como aceite ponta a ponta.

## Próxima execução após o Plan 113

- **Execução 01, pré-flight local (2026-11-28 08:01 +08): BLOCKED.** O servidor ADB já existente retornou 0 dispositivos; foram encontrados 0 AVDs na pasta padrão. O shell atual tem display configurado, portanto não foi aceito como host headless. A URL de Relay HTTPS de teste ainda não foi confirmada para esta execução. Nenhum Relay foi contatado, não se criou sessão de teste nem se instalou APK.
- **Rechecagem:** telefone PGT-AN20 / Android 16 conectado pelo ADB sem fio (`device`). O App instalado informa `1.2.11` (`versionCode=19`) e seu `base.apk` corresponde ao [APK documentado no Plan 111](./111-chat-stop-icon-consistency.md), não ao candidato W4 do Plan 113. A conexão ADB confirma acesso ao telefone, não o isolamento da rota ou a configuração do Relay. Nada foi instalado, alterado ou pareado.
- **Rechecagem do Relay:** `relay.clawedu.xin:3000` é o endereço usado no [Plan 106](./106-tool-card-single-completion.md). No shell atual, `http://relay.clawedu.xin:3000/health` retornou HTTP 200; `https://relay.clawedu.xin:3000/health` falhou com `SSL routines::wrong version number` (curl 35). O teste de `https://relay.clawedu.xin/health` na porta 443 falhou com `SSL: certificate subject name 'OpenWrt' does not match target hostname 'relay.clawedu.xin'` (curl 60). Isso não verifica o caminho do telefone. Não usar HTTP para parear nem desabilitar validação TLS.
- **Linux headless isolado validado offline:** contêiner Linux amd64, sem TTY/display/Cockpit, usuário sem privilégios e sem rede. `node:24-bookworm-slim` (`sha256:873f586f3794f52281bd039bf02c048a0be08fde619338f9941bad1eb6b34530`), Node `v24.22.3`, Pi `1.6.0`. O RPC `get_commands` retornou exatamente um comando `remote-pi` de fonte `extension`. Carregou `pi-extension/dist/index.js` com SHA-256 `0a8dc93a02c6e9efba765dccdf5d540c90af4512aa73e95c5a2793cdabadbfe2`, em montagem somente leitura e HOME temporário sem credenciais. Sem processo ou contêiner restante; imagem oficial fica em cache. Ainda falta verificar o isolamento de rede na topologia online.
- **TLS e alternativa:** a conexão direta ao AAAA público do Relay próprio reproduziu os erros nas duas portas, mesmo sem resolução Fake-IP. No host `router-relay`, inspeção SSH somente leitura mostrou `80/443/3000` já ocupadas, redirecionamento HTTP do uHTTPd ativo e nenhum certificado gerenciado para o domínio encontrado nos locais padrão; a URL de pré-verificação no caminho HTTP-01 retornou 403. Não foi escrita configuração. O [Relay público documentado](../relay/README.md#public-relay), `https://relay-rp1.jacobmoura.work/health`, retornou HTTP 200 com validação TLS 1.3. É infraestrutura de terceiro e foi explicitamente recusada para este teste; não usar nem como fallback.
- **Baseline de inventário, não da implantação:** `pi --version`: `1.6.0` (local); manifests: App `1.2.11+19`, Extension `0.7.0`, Relay `0.3.3`. Registrar as versões efetivas e o identificador do APK na topologia de teste; os manifests não provam o que está rodando.

| Passo | Execução 01 | Condição de retomada |
| --- | --- | --- |
| 1. Topologia | BLOCKED: ADB do telefone e runtime headless offline verificados; HTTPS próprio ainda não passa | Validar o HTTPS próprio no telefone e comprovar que o Pi de teste não tem porta publicada ou rota direta do telefone. |
| 2. Pareamento e primeiro turno | BLOCKED, não executado | Passo 1 passou; observar o marcador sintético nos dois lados. |
| 3. Queda e volta de rede | BLOCKED, não executado | Primeiro turno válido uma única vez; interromper somente a rede do telefone de teste. |
| 4. Reinício do Pi | BLOCKED, não executado | Rede recuperada sem novo pareamento; reiniciar somente a sessão Pi isolada. |

No host headless aprovado, iniciar o Pi de teste com `REMOTE_PI_RELAY` apontando explicitamente para a URL autorizada. Confirmar o endpoint efetivo com `/remote-pi config`, verificar `/health` com TLS normal e só parear após `/remote-pi relay status`; não cair para o Relay padrão se faltar configuração.
- No ambiente isolado, registrar versões de App/Extension/Relay/Pi, build do App e caminhos das evidências antes de parear. Executar os passos 1–4 na ordem, com conversa de teste: um turno visível uma única vez; depois de cair a rede, histórico preservado sem novo pareamento; após reiniciar Pi, mesma sessão, sem duplicata. Registrar `PASS`, `FAIL` ou `BLOCKED` por passo, sem QR, tokens ou conteúdo real.
- Se houver também autorização de build/deploy e um dispositivo isolado, aproveitar a janela para a medição de [Plan 113 W4](./113-app-chat-stability-efficiency.md), com builds de baseline e candidato identificados. Aprovação funcional deste smoke e medição de desempenho são aceites separados. O APK que já está instalado não deve ser presumido como candidato W4.

## HTTPS no Relay próprio para o smoke

- **Entrada de teste proposta:** `https://relay.clawedu.xin:8443`, nginx → `http://127.0.0.1:3000`. `router-relay` tem `ngx_http_ssl_module` e o Relay de loopback responde 200 em `/health`. Não havia listener em `8443` na inspeção; não substituir uHTTPd ou mexer nos listeners `80/443` de administração nem no Relay `3000` existente.
- **Certificado:** emitir para `relay.clawedu.xin` por ACME DNS-01 via Cloudflare DNS (`_acme-challenge.relay.clawedu.xin`); a zona usa NS Cloudflare. Usar acesso delegado ou token limitado à zona e entregue por mecanismo de segredos, não por conversa. Usar DNS-only para tráfego direto, certificado com cadeia completa, chave com modo `0600` e renovação automática com validação e recarga apenas do proxy dedicado.
- **Proxy e firewall:** TLS 1.3, HTTP/1.1 para o upstream com repasse de `Upgrade` e `Connection` para WebSocket; preservar o URI e os endpoints HTTP (incluindo `/health`). Validar a configuração separada com `nginx -t` antes de iniciar. Se for necessário abrir acesso, autorizar só TCP/8443 para o serviço e preservar acesso administrativo e clientes no 3000. O domínio tinha AAAA e nenhum A; confirmar caminho IPv6 no telefone em rede móvel. Se a rede de teste não alcançar IPv6/8443, planejar entrada própria dual-stack/443 separada em vez de reaproveitar o listener de administração.
- **Aceite e rollback:** `curl --fail --tlsv1.3 https://relay.clawedu.xin:8443/health` deve retornar 200 sem `-k`; validar WSS e um turno em rede móvel antes de apontar outras sessões. Pi e App recebem a URL `https://…:8443`; o App converte para WSS ao abrir o socket. Em falha, retirar só o listener/regra novos e reverter a seleção de endpoint do teste. Não há exposição nova, emissão de certificado ou alteração de firewall ainda.

### Execução em 2026-11-28 (+08)

- **Verificado em `router-relay`:** com nginx temporário vinculado só a `127.0.0.1:8443` e certificado descartável explicitamente confiado pelo curl, `/health` retornou 200 com TLS 1.3, TLS 1.2 foi recusado e o upgrade WebSocket retornou 101 no Relay e através do proxy. O processo e os certificados temporários foram removidos; os hashes de `/etc/config/firewall`, `/etc/config/uhttpd` e `/etc/nginx/uci.conf` não mudaram.
- **Bloqueio nessa tentativa: publicação do TXT na Cloudflare.** O pedido Let's Encrypt ECC foi iniciado em modo manual; o estado necessário para retomá-lo está em `~/.cache/remote-pi-plan92/https/acme/` no host de operação (chave do domínio `0600`). Não foi encontrado acesso DNS configurado nos locais padrão verificados. Depois de publicar o TXT, confirmar a propagação pública e retomar o mesmo pedido com `acme.sh --renew --ecc -d relay.clawedu.xin` no volume existente. DNS manual serve para este teste, não configura renovação automática.
- **Pendente nessa tentativa:** emissão do certificado público, listener/regra WAN, teste móvel e roundtrip Plan 92. ADB sem fio foi reconectado ao PGT-AN20; nenhum APK, pareamento ou endpoint do App foi alterado. Cloudflare e Google DoH confirmam domínio somente AAAA, sem proxy DNS na entrada atual.

### Estado após a implantação LAN (2026-11-28, +08)

- **PASS, somente host de operação → LAN:** `curl -q --noproxy '*' --resolve relay.clawedu.xin:443:192.168.31.11 https://relay.clawedu.xin/health` confirmou HTTP 200, `ssl_verify_result=0`, `status=ok`, Relay `0.3.3`. O certificado público já está implantado no vhost LAN; a etapa manual de TXT acima é histórica. Não foi aberta a porta WAN 443, pois o listener também atende o painel de administração. Não usar `https://…:3000` (essa porta continua HTTP).
- **PASS, somente smoke funcional do App:** PGT-AN20 com APK `1.2.11` / `2019` verificado; três retornos do segundo plano mantiveram o endpoint LAN HTTP e havia conexão TCP estabelecida. Veja [Plan 113](./113-app-chat-stability-efficiency.md). O App não foi migrado para HTTPS.
- **BLOCKED, aceite do Plan 92 não alterado:** falta o endpoint HTTPS/WSS autorizado e alcançável por uma rede móvel sem rota direta ao Pi isolado, além de uma janela/dispositivo de teste que não interrompa o App em uso. A validação LAN não cobre pareamento, turno ou recuperação fora da LAN.

### Ensaio local em container (2026-11-28, +08)

- **PASS, apenas transporte autenticado e reconexão:** Pi `1.6.0` headless Linux amd64, Extension `0.7.0` e Relay `0.3.3` num container isolado, sem interfaces externas ou portas publicadas; Relay em `127.0.0.1:36933`. Extension passou `connected → reconnecting → connected` sem trocar o processo Pi; `/health.conns` foi `0 → 1 → 1 → 0` antes do Pi, após autenticação, após reinício do Relay descartável e após saída do Pi. O RPC listou `remote-pi` uma vez antes e depois. Recibos em `/tmp/plan92-local-relay.C3MBySDz/`; children, containers e listeners descartáveis removidos.
- Não houve uso de smartphone, pareamento, turno de modelo nem reinício do Pi. Ambiente e Relay de produção intocados; o aceite móvel/WAN acima segue bloqueado.

## Próximos planos

Primeira execução: **Extension** coordena o terminal e registra evidência; **App** opera o telefone e valida o histórico; **Relay** só entra se houver falha atribuída ao Relay ou se faltar ambiente de teste autorizado. Nenhuma implementação é despachada antes de uma falha reproduzida. Só abrir correção no componente responsável; segundo SO móvel, fluxo de interação/approval durante queda, queda abrupta do Pi e perda prolongada de rede ficam fora deste smoke inicial.
