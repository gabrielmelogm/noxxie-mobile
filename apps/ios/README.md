# Noxxie para iPhone

Cliente nativo do [Noxxie](https://github.com/gabrielmelogm/noxxie) para iOS, em Swift e
SwiftUI, desenvolvido no Linux com o [xtool](https://github.com/xtool-org/xtool), sem Xcode.

## O que já funciona

- Login com Google ou Discord pelo navegador (mesmo fluxo do desktop, veja abaixo)
- Lista de servidores, canais de texto e não lidas
- Categorias de canais na mesma ordem do computador, com recolher e expandir salvo na conta. Quem
  tem **Gerenciar canais** cria, edita, exclui e arrasta em **Opções do servidor**
- Chat em tempo real: histórico paginado, envio otimista, responder, reagir, editar, apagar,
  menções, links, imagens e anexos, indicador de digitação
- O chat abre na primeira não lida e só acompanha o final se a pessoa já estava nele. A leitura
  avança conforme as mensagens aparecem; a partir de três não lidas uma guia leva até a primeira,
  e um botão volta ao final quando se está a mais de uma tela dele
- Busca de mensagens nos servidores e nas conversas diretas, pela lupa de **Servidores** e de
  **Mensagens**, abrindo a conversa na mensagem achada
- Encaminhar uma mensagem (segurar nela) para até 5 canais ou conversas, com comentário; a origem
  aparece no cartão e abre o canal, sem revelar canais privados a quem não tem acesso
- Envio de fotos, vídeos e documentos pelo **+**: recentes, galeria inteira, câmera e arquivos, até
  10 por mensagem e 15 MB cada, com legenda, progresso e reenvio que não sobe de novo o que já
  subiu. HEIC vira JPEG e MOV vira MP4 (H.264), porque a API não reconhece os originais como mídia,
  e a localização sai das fotos JPEG e do que é convertido. Emojis e GIFs ficam no botão da carinha
- Prévia do primeiro link da mensagem (artigo, vídeo, reel ou post), com o player do YouTube e do
  Instagram dentro do cartão, e no campo de mensagem, onde dá para enviar sem ela
- Mensagens diretas e amigos (aceitar, recusar, abrir conversa, status)
- Status (disponível, ausente, não perturbe) e logout
- Chamadas de voz: entrar e sair das salas, microfone, som, alto-falante, quem está falando,
  quem está em cada sala, áudio em segundo plano, ser chamado para uma sala, e assistir à
  tela e à câmera que os outros compartilham (com o som da tela), além de compartilhar
  a própria câmera com desfoque ou imagem de fundo
- Configurações pela aba **Você**: conta, edição de perfil, idioma, notificações, dispositivos
  e volumes da chamada, sensibilidade do microfone e prévia da câmera
- Foto de perfil: da galeria ou da câmera, com recorte circular (arrastar, pinça e zoom), GIF do
  Klipy ou a foto do Discord. Sobe um quadrado de 512 px e o servidor compacta em WebP
- Notificação push quando alguém de um servidor em comum entra numa sala de voz e você não
  está numa chamada, com o app aberto ou fechado (como no desktop)
- Entrar em servidores por link ou código de convite, criar servidores, convidar pessoas
  (link com validade e limite de usos, ou direto para amigos por mensagem), adicionar amigos
  pelo nome e chamar alguém para a sala de voz em que você está
- Noxxie Pro em **Você**: o paywall com a tabela Grátis × Pro e o preço vindos de `GET /config`,
  e, para quem é Pro, a tela do selo (mostrar ou esconder, onde aparece e a assinatura). O selo
  aparece no perfil e ao lado do nome nas mensagens. Ainda sem cobrança: "Assinar" e
  "Restaurar compra" só avisam que a assinatura chega em breve (o Pro é concedido pelo admin)
- Telas em Liquid Glass seguindo o protótipo do iPhone, com o gesto de deslizar da borda para
  voltar em todas as telas

Ainda não tem: compartilhar a própria tela, push de mensagens,
criar canais, as configurações de servidor (fora a moderação: filtro de palavras
e castigos) e chamadas diretas (a API só tem salas de voz).

## Estrutura

```
Package.swift            pacote SwiftPM lido pelo xtool
xtool.yml                bundle id, Info.plist e ícone
Resources/               Info.plist e ícone (AppIcon.svg -> AppIcon.png)
Sources/NoxxieKit/       só Foundation: modelos, REST, realtime, PKCE (testável no Linux)
Sources/Noxxie/          app SwiftUI
  App/                   entrada, estado global (AppModel), tema, Keychain, push
  Auth/                  login pelo navegador + servidor de loopback
  Chat/                  ChatModel, tela de conversa, envio de arquivos e prévia de link
  Moderation/            filtro de palavras e castigos do servidor
  Voice/                 chamadas: VoiceModel (WebRTC), Peer e as telas da chamada
  Views/                 servidores, DMs, amigos, perfil
Tests/NoxxieKitTests/    testes do NoxxieKit
scripts/                 setup.sh, test.sh e fix-swift-arch.sh
```

O app conversa com `https://api.noxxie.io/api` (REST, `Authorization: Bearer`) e com
`wss://api.noxxie.io/api/realtime` (autenticação no primeiro frame, `resume` depois de deploy,
reconexão rápida no código 1012). Os tipos espelham `packages/shared/src/index.ts`.

### Chamadas

As chamadas usam o WebRTC nativo (pacote [stasel/WebRTC](https://github.com/stasel/WebRTC),
um xcframework que o xtool embute em `Noxxie.app/Frameworks`). É a mesma malha P2P do
desktop: a API só repassa a sinalização (`voice.signal`) e diz quem está na sala, e o STUN/TURN
vem de `GET /voice/config`. As regras de negociação que precisam bater com o desktop e com o
motor nativo do Linux (quem faz a primeira oferta, quem cede numa colisão, nome dos streams de
tela e câmera, Opus estéreo) ficam em `NoxxieKit/VoiceProtocol.swift`, com testes.

O iPhone manda o microfone e, quando ligada, a câmera (`voice.state.camera` e o stream `camera`
na sinalização). Os efeitos de fundo usam o Vision no aparelho. O `UIBackgroundModes: audio`
mantém a chamada e o WebSocket vivos em segundo plano; a câmera é desligada ao sair do app.

### Notificações push

O app fechado não tem WebSocket, então o aviso de "fulano entrou em #sala" vem pelo APNs, enviado
pela API (`apps/api/src/push.rs` no repositório principal). A API escolhe quem recebe com as
mesmas regras do desktop: quem vê a sala, menos quem entrou, quem está numa chamada, em "não
perturbe" ou com o canal silenciado. O app:

- pede a permissão e o token ao entrar na conta e o registra em `PUT /push/devices`, a cada
  abertura (`PushNotifications`); o token fica ligado à sessão, então sair da conta para os avisos;
- descobre se o token é do sandbox ou de produção pelo `aps-environment` do
  `embedded.mobileprovision`;
- mostra o aviso também com o app aberto, menos durante uma chamada; tocar nele abre o servidor;
- remove o aparelho da API quando os avisos de voz ou a permissão geral são desativados
  em **Você > Notificações**.

Requisitos: o entitlement `aps-environment` (`Resources/Noxxie.entitlements`, ligado no
`xtool.yml`) só é aceito com uma conta do **Apple Developer Program**; com Apple ID gratuito a
Apple não libera push e a assinatura falha (tire a linha `entitlementsPath` do `xtool.yml` para
voltar a instalar sem push). A API precisa de `APNS_KEY_ID`, `APNS_TEAM_ID` e `APNS_KEY` (a chave
`.p8` de developer.apple.com > Keys, com "Apple Push Notifications service").

### Login

A API só aceita redirect de OAuth para `http://127.0.0.1:<porta>` (plataforma `desktop`) ou
para o cliente web, e não tem esquema de URL para iOS. Por isso o app faz como o desktop:
abre um servidor HTTP só na interface de loopback (`LoopbackServer`, Network.framework),
mostra a página do Google ou do Discord num `ASWebAuthenticationSession` e recebe o redirect
nesse servidor. O token fica no Keychain.

**Continuar com a Apple** aparece quando `GET /auth/apple/config` responde `enabled: true`. O
app manda à API o token de identidade, o código de autorização, o nonce original e o nome, que a
Apple só informa no primeiro login. Exige "Sign in with Apple" ativo no App ID `dev.noxxie.ios` e
o entitlement `com.apple.developer.applesignin`, que, como o do push, precisa de uma conta do
Apple Developer Program.

Para um login "nativo" (esquema próprio e client ID iOS do Google), a API precisaria de uma
plataforma `ios`. Com ela, o `LoopbackServer` deixaria de ser necessário.

## Ambiente (Linux)

Ferramentas usadas neste projeto:

| O quê | Onde |
|---|---|
| Swift 6.4.3 (swiftly) | `~/.local/share/swiftly`, carregado pelo `~/.zshrc` |
| xtool [2.0.0-beta.2](https://github.com/xtool-org/xtool/releases/tag/2.0.0-beta.2) ou mais recente | `xtool` no PATH; sem FUSE 2, use o AppImage com `APPIMAGE_EXTRACT_AND_RUN=1` |
| usbmuxd, libimobiledevice, zip | pacotes do Arch; o udev sobe o usbmuxd ao conectar o iPhone |

Para exibir o Liquid Glass nativo, o app precisa ser compilado com o SDK do iOS 26 ou mais recente.
No Linux, o xtool 1.24.0 gravava a versão mínima do app (iOS 17) como se fosse a versão do SDK,
o que mantinha a barra de abas antiga mesmo em iPhones atualizados. O xtool 2.0.0-beta.2
[corrige a versão no binário](https://github.com/xtool-org/xtool/pull/452) e mantém o suporte ao iOS 17.

### Preparar e rodar

```sh
./scripts/setup.sh    # uma vez; pode repetir, pula o que já está pronto
xtool dev             # compila, assina, instala e abre o app no iPhone
```

O `setup.sh` corrige as bibliotecas do Arch (`fix-swift-arch.sh`), instala o SDK do iOS,
faz o login na Apple e lista o iPhone conectado. Duas coisas a Apple não deixa automatizar:

- **Xcode.xip:** o SDK do iOS sai dele, e o download exige login no site da Apple. O script
  abre a página, espera o arquivo aparecer em `~/Downloads` e segue sozinho (ou passe o caminho:
  `./scripts/setup.sh ~/Downloads/Xcode_27.1.xip`).
- **Apple ID:** necessário para assinar o app. O xtool pergunta uma vez e guarda a sessão.
  "Password" funciona com qualquer Apple ID, mas usa APIs privadas da Apple (prefira uma conta
  separada); "API Key" exige o Apple Developer Program.

No iPhone, na primeira vez: ative o **Modo de desenvolvedor** (Ajustes > Privacidade e
segurança) e confie no desenvolvedor (Ajustes > Geral > VPN e gerenciamento de dispositivos).
Com Apple ID gratuito o app vale 7 dias; rode `xtool dev` de novo para renovar.

Para tirar os avisos "no version information available" do libxml2:
`sudo pacman -S libxml2-legacy && ./scripts/fix-swift-arch.sh`.

Outros comandos:

```sh
xtool dev build             # só compila o .app
xtool dev build --ipa       # gera um .ipa
xtool dev generate-xcode-project   # para abrir num Mac, se precisar
```

### App Store

```sh
./scripts/build-store.sh 12   # número do build, maior que o último enviado
```

Gera `xtool/Noxxie.ipa` em modo release, com `aps-environment` de produção, sem mudar os arquivos
do repositório. O arquivo sai **sem a assinatura de distribuição**: assinar com o certificado e o
perfil da App Store e enviar ao App Store Connect são passos à parte, e a documentação do xtool que
lemos não descreve nenhum dos dois. O caminho conhecido é um Mac com Xcode
(`xtool dev generate-xcode-project`).

- O app da loja não traz `embedded.mobileprovision`; sem ele, o token de push é registrado como de
  produção (`PushEnvironment`).
- `Resources/PrivacyInfo.xcprivacy` declara o uso de `UserDefaults` e os dados coletados. Mantenha-o
  igual às respostas de privacidade do App Store Connect.

### Testes

O `NoxxieKit` (modelos, REST, realtime e PKCE) compila e roda testes no Linux, sem o SDK do
iOS:

```sh
./scripts/test.sh
```

O script define `NOXXIE_KIT_ONLY=1`, que tira o alvo SwiftUI do pacote, já que o Linux não
tem SwiftUI.
