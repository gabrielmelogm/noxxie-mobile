# Noxxie para Android: mapa

Base: [`gabrielmelogm/noxxie`](https://github.com/gabrielmelogm/noxxie), commit `133eb98` (15/12/2026).
O app Android é mais um cliente da mesma API: mesmas contas, servidores e canais do desktop.

## O que já existe aqui

`:api` é um módulo Kotlin puro (sem Android), com testes que rodam na JVM:

| Arquivo | Conteúdo | Origem no Noxxie |
|---|---|---|
| `Models.kt` | Tipos da API | `packages/shared/src/index.ts` |
| `NoxxieApi.kt` | Rotas HTTP, upload e erros | `apps/desktop/src/lib/api.ts`, `files.ts` |
| `RealtimeProtocol.kt` | Eventos e comandos do WebSocket | `packages/shared/src/index.ts` |
| `Realtime.kt` | Conexão, reconexão e retomada | `apps/desktop/src/lib/realtime.ts` |
| `LinkPreview.kt` | Prévia de link: tipos, prazo da busca, player aceito e qual link do texto conta | |
| `ChatScroll.kt` | Rolagem e leitura do chat: onde abre, guia de não lidas, volta ao final; trecho da busca | `apps/desktop/src/lib/chatScroll.ts` |
| `Moderation.kt` | Filtro de palavras do servidor e castigos: tipos, prazos e textos | `packages/shared/src/index.ts` |
| `Forward.kt` | Mensagem encaminhada: origem, destinos e ids do envio | `packages/shared/src/index.ts` |
| `MediaUpload.kt` | Limites, avisos e textos do envio de mídias; HEIC e grade | |

Ficaram de fora: `screen.*` (desenho na tela compartilhada) e `app.update` (versão do desktop), que
chegam como `RealtimeEvent.Unknown`; e rotas que não são
de cliente (`/releases/notify`, `/discord/callback`).

`:app` é o aplicativo, em Jetpack Compose com Material 3: `data/` (estado, tempo real,
login, chamada WebRTC, câmera) e `ui/` (telas). Só o player de links usa WebView (`ui/LinkPreview.kt`). A versão de desenvolvimento tem um botão
"Ver demonstração" no login, com dados de exemplo e sem rede.

Gerar o APK: `JAVA_HOME=~/.local/jdk/jdk-21.0.13.1+2 ./gradlew :app:assembleDebug`

Publicar no Google Play: o workflow **Android (Google Play)**, disparado à mão no GitHub, gera o
`.aab` assinado. Ele precisa de quatro segredos:

- `ANDROID_KEYSTORE`: a chave de envio em base64 (`base64 -w0 envio.jks`);
- `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` e, se for diferente, `ANDROID_KEY_PASSWORD`.

A chave se cria uma vez, fora do repositório, e precisa de cópia de segurança:
`keytool -genkeypair -keystore envio.jks -alias noxxie -keyalg RSA -keysize 4096 -validity 10000`

O `versionCode` é o número da execução do workflow, que só cresce; o `versionName` é digitado ao
disparar. Na sua máquina, `./gradlew :app:bundleRelease` lê `NOXXIE_KEYSTORE` (caminho),
`NOXXIE_KEYSTORE_PASSWORD`, `NOXXIE_KEY_ALIAS`, `NOXXIE_KEY_PASSWORD`, `NOXXIE_VERSION_CODE` e
`NOXXIE_VERSION_NAME`; sem a chave, o arquivo sai sem assinatura.

Testes do `:api`: `JAVA_HOME=~/.local/jdk/jdk-21.0.13.1+2 ./gradlew :api:test`

## O que falta no backend

### 1. Push (PR gabrielmelogm/noxxie#263)
O PR envia pelo Firebase as mensagens, as entradas em salas e as chamadas (`voice.ring`). O app já recebe
(`data/Push.kt`, `RingActivity.kt`). Enquanto o PR não entra, `GET /push/config` responde 404 e o app
segue sem notificações com ele fechado.

### 2. Login com Google (funciona, mas convém ajustar)
`POST /auth/google` só aceita `platform: desktop` (redirect `http://127.0.0.1:<porta>`) ou `web`.
- **Sem mexer na API:** usar o fluxo `desktop`: Custom Tab mais um servidor local temporário. É o que o
  app faz. O retorno foi testado no emulador com uma página de login simulada, não com Google ou Discord reais. O app pode ser encerrado com o navegador aberto, e o login se
  perde. Além disso, reusa no Android um client ID de desktop, algo que o Google pode restringir.
- **Recomendado:** Credential Manager no app e uma rota que receba o ID token. Essa rota precisa
  **verificar a assinatura** do token: o código atual só confere os claims, o que é seguro apenas
  porque o token vem direto do Google.

O login com Discord usa o mesmo retorno local (`platform: desktop`, `port`, `state`) e tem a mesma limitação.

### 3. Links de convite
Os links são `https://app.noxxie.io/?invite=<uuid>`. Para abrirem no app, o site precisa publicar
`/.well-known/assetlinks.json`. Sem isso, dá para colar o link no app.

## Arquitetura

```
:app   ui/ (Compose) → data/Store (estado observável em memória) → NoxxieApi e Realtime
                     → data/Call (WebRTC) → data/CallService (serviço em primeiro plano)
:api   cliente HTTP e WebSocket
```

- **Token:** cifrado com uma chave do Android Keystore e fora do backup (`Vault`, em `Prefs.kt`).
- **Imagens:** Coil com GIF. As URLs `/api/files/...` passam por `mediaUrl()`, não exigem token e
  redirecionam para o bucket.
- **Anexos:** `ui/MediaDrawer.kt` é a gaveta (recentes pelo `MediaStore`, galeria, câmera, documento e GIF);
  `ui/Attachments.kt` tem a bandeja, o envio, a grade da conversa e a tela cheia, com Media3 nos vídeos.
  Os rascunhos ficam num `ViewModel` da conversa e sobrevivem ao giro da tela. HEIC vira JPEG no aparelho
  (até 4096 px) e o tamanho é conferido de novo. A API não manda capa nem duração de vídeo: o app lê as duas do arquivo.
- **Rolagem da conversa:** abre na primeira não lida (uma página de cada lado) e só acompanha o final se a
  pessoa já estava nele. A leitura avança com o que aparece na tela. `data/ChatHistory.kt` carrega o histórico,
  que pode ter mensagens por carregar abaixo (`ChatLog.hasNewer`), e `ui/ChatScroll.kt` posiciona a lista, com a
  guia (a partir de 3 não lidas) e o botão de ir ao final (a mais de uma tela).
- **Permissão das fotos:** pedida ao abrir a gaveta. `READ_EXTERNAL_STORAGE` até o Android 12,
  `READ_MEDIA_IMAGES` e `READ_MEDIA_VIDEO` no 13, e acesso parcial (`READ_MEDIA_VISUAL_USER_SELECTED`) no 14 ou
  mais novo. Sem ela, só os recentes somem.
- **Prévia de link:** a API monta e manda em `linkPreview`; o app nunca visita o link. `loading` com mais de
  15 s e tipos desconhecidos aparecem sem prévia. O player é a página `/api/embed/...` da API num WebView, que
  só abre esse endereço, manda o resto para o navegador e é destruído quando o cartão sai da tela.
- **Voz:** WebRTC (`io.github.webrtc-sdk:android`) e serviço em primeiro plano com tipos `microphone` e `camera`.
- **Visual:** telas do protótipo "Noxxie — telas do app" (aba Android, `android-m3.css`) com os tokens
  Volt Lime: marca `#D4F542`, fundo `#1A1A1A`, superfície `#1E1E1E`, Material 3 com Roboto. As peças
  comuns (barra de 64 dp, título grande, listas de largura total, FAB, cápsulas) ficam em `ui/Kit.kt`.
  Textos só em pt-BR por enquanto.
- **Nome do pacote:** `dev.noxxie.android`, seguindo `dev.noxxie.desktop` e `dev.noxxie.ios`.

## Telas e API

| Tela | HTTP | Tempo real |
|---|---|---|
| Entrar | `googleConfig`, `googleLogin`, `discordAuthStart`, `discordLogin`, `discordConsent` | |
| Servidores e canais | `servers`, `channels`, `reads`, `mutes` | `server.*`, `channel.*`, `channels.changed`, `read.updated` |
| Categorias e ordem | `categories`, `createCategory`, `updateCategory`, `categoryAccess`, `deleteCategory`, `collapseCategory`, `moveChannel` | `categories.changed`, `category.collapsed` |
| Conversa | `messages`, `sendMessage`, `forwardMessage`, `linkPreview`, `editMessage`, `deleteMessage`, `react`, `pin`, `pins`, `markRead` | `message.*`, `typing` |
| Anexos e GIFs | `uploadFile`, `files`, `deleteFile`, `gifs` | |
| DMs e amigos | `dms`, `openDm`, `friends`, `addFriend`, `acceptFriend`, `removeFriend` | `dm.created`, `friends.changed`, `presence.updated` |
| Perfil | `profile`, `activities`, `updateProfile`, `uploadAvatar`, `removeAvatar`, `discord`, `updateDiscord` | `user.updated`, `activity.updated` |
| Busca | `search` | |
| Convite | `previewInvite`, `joinInvite`, `shareInvite` | |
| Sala de voz | `voiceConfig`, `voiceMute`, `voiceMove`, `voiceDisconnect` | `voice.*` |
| Administração | membros, cargos, banimentos, convites, acesso a canais | `member.*`, `roles.updated` |
| Moderação e castigos | `filter`, `saveFilter`, `testFilter`, `timeouts`, `giveTimeout`, `endTimeout`, `ownTimeouts` | `timeout.updated`, `timeouts.changed` |
| Configurações | `exportData`, `deleteAccount`, `logout`, `discord*` | `discord.*` |

## Regras que o app precisa respeitar

1. **Recarregar nos momentos certos:** dados da conta em `ready`; dados do servidor aberto em
   `server.snapshot`. Antes disso, pode haver um buraco entre o HTTP e os eventos.
2. **Ids de mensagem** são números de 64 bits em texto. Ordene com `toLong()`.
3. **Envio:** gere o `clientId` uma vez e repita o mesmo ao tentar de novo; a API não duplica.
4. **Deploy:** a API fecha o WebSocket com `1012`. `Realtime` volta em até 1 s e mantém o `peerId`;
   numa chamada, envie `JoinVoice(resume = true)`.
5. **Segundo plano:** WebSocket aberto significa "online" para os outros. Feche ao sair da tela,
   exceto durante uma chamada.
6. **Limites:** mensagem de 4000 caracteres; 10 arquivos por mensagem; 15 MB por arquivo e 1 GB por
   pessoa; 10 mensagens a cada 10 s. Num `429`, espere `retryAfter`.
7. **Permissões:** some os bits dos cargos da pessoa com os do @everyone; o dono pode tudo. A API
   valida de qualquer forma; no app, isso só decide o que mostrar.

### Voz
As chamadas são ponto a ponto: uma `PeerConnection` por pessoa, com 8 por sala no padrão da API.
- Quem tem o **menor** `peerId` faz a primeira oferta. Em colisão, quem tem o **maior** cede (*perfect negotiation*).
- Guarde os candidatos ICE que chegarem antes da descrição remota.
- `streams` diz se cada vídeo é `screen` ou `camera`; leia antes de aplicar a descrição.
- `serverMuted`: pare de tocar a voz da pessoa.
- Com muita gente, câmera e tela pesam no celular: cada vídeo é enviado uma vez por participante.
  Use `screenPaused` para não receber a tela que não está visível.

## O que falta no app

1. **Ligar as notificações com o app fechado:** o app e a API estão prontos (PR gabrielmelogm/noxxie#263).
   Faltam o merge, o projeto no Firebase e as variáveis no deploy. O app busca os dados do Firebase em
   `GET /push/config`, então não precisa de `google-services.json` (`data/Push.kt`).
2. **Enviar a tela do celular:** hoje o app só recebe a tela dos outros.
3. **Inglês e espanhol:** a escolha de idioma vale para a conta, mas os textos do app estão em pt-BR.
4. **Testes em aparelhos reais:** login do Discord (o do Google já funcionou), chamada em redes diferentes (TURN),
   Bluetooth, recorte de pessoa no fundo da câmera, gaveta de anexos em cada faixa de permissão, app de câmera,
   HEIC e o player de links.

Chamada direta entre duas pessoas não existe na API: só em salas de servidores.

## Antes de publicar

- O repositório do Noxxie não tem licença. Combine com o autor o uso do nome, da marca e da API de produção.
- O Google Play exige uma declaração para `READ_MEDIA_IMAGES` e `READ_MEDIA_VIDEO` (Play Console, "Permissões de
  fotos e vídeos"): explique os recentes da gaveta de anexos. Sem aprovação, a versão é recusada.
- Para desenvolver, suba a API local (`npm run services:up` no Noxxie) e passe outra `baseUrl` ao `NoxxieApi`.
  No emulador, o computador é `10.0.2.2`.
