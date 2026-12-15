# noxxie para iPhone

Cliente nativo do [noxxie](https://github.com/gabrielmelogm/noxxie) para iOS, em Swift e
SwiftUI, desenvolvido no Linux com o [xtool](https://github.com/xtool-org/xtool), sem Xcode.

## O que já funciona

- Login com Google ou Discord pelo navegador (mesmo fluxo do desktop, veja abaixo)
- Lista de servidores, canais de texto e não lidas
- Chat em tempo real: histórico paginado, envio otimista, responder, reagir, editar, apagar,
  menções, links, imagens e anexos, indicador de digitação
- Mensagens diretas e amigos (aceitar, recusar, abrir conversa, status)
- Status (disponível, ausente, não perturbe) e logout

Ainda não tem: chamadas de voz, compartilhamento de tela, envio de arquivos, notificações push,
criar servidores e canais e as configurações de servidor.

## Estrutura

```
Package.swift            pacote SwiftPM lido pelo xtool
xtool.yml                bundle id, Info.plist e ícone
Resources/               Info.plist e ícone (AppIcon.svg -> AppIcon.png)
Sources/NoxxieKit/       só Foundation: modelos, REST, realtime, PKCE (testável no Linux)
Sources/Noxxie/          app SwiftUI
  App/                   entrada, estado global (AppModel), tema, Keychain
  Auth/                  login pelo navegador + servidor de loopback
  Chat/                  ChatModel e tela de conversa
  Views/                 servidores, DMs, amigos, perfil
Tests/NoxxieKitTests/    testes do NoxxieKit
scripts/                 test.sh e fix-swift-arch.sh
```

O app conversa com `https://api.noxxie.io/api` (REST, `Authorization: Bearer`) e com
`wss://api.noxxie.io/api/realtime` (autenticação no primeiro frame, `resume` depois de deploy,
reconexão rápida no código 1012). Os tipos espelham `packages/shared/src/index.ts`.

### Login

A API só aceita redirect de OAuth para `http://127.0.0.1:<porta>` (plataforma `desktop`) ou
para o cliente web, e não tem esquema de URL para iOS. Por isso o app faz como o desktop:
abre um servidor HTTP só na interface de loopback (`LoopbackServer`, Network.framework),
mostra a página do Google ou do Discord num `ASWebAuthenticationSession` e recebe o redirect
nesse servidor. O token fica no Keychain.

Para um login "nativo" (esquema próprio e client ID iOS do Google), a API precisaria de uma
plataforma `ios`. Com ela, o `LoopbackServer` deixaria de ser necessário.

## Ambiente (Linux)

Pré-requisitos já instalados nesta máquina:

| O quê | Onde |
|---|---|
| Swift 6.4.3 (swiftly) | `~/.local/share/swiftly` (carregue com `. ~/.local/share/swiftly/env.sh`) |
| xtool 1.24.0 | `~/.local/bin/xtool` -> AppImage extraído em `~/.local/share/xtool` |
| usbmuxd, libimobiledevice | pacotes do Arch |

No Arch, o toolchain do Swift (compilado para Ubuntu) procura `libncurses.so.6` e
`libxml2.so.2`. Rode `scripts/fix-swift-arch.sh` depois de instalar ou atualizar o
toolchain. Para tirar os avisos "no version information available", instale
`libxml2-legacy` (`sudo pacman -S libxml2-legacy`) e rode o script de novo.

O AppImage do xtool foi extraído (`--appimage-extract`) porque o sistema não tem FUSE 2.

### Configurar o xtool (uma vez)

1. Baixe o **Xcode 27.1** (`.xip`) em <https://developer.apple.com/download/all/?q=Xcode>,
   pelo navegador, com seu Apple ID.
2. Rode `xtool setup`:
   - escolha o login: chave de API (conta paga do Apple Developer Program) ou senha
     (qualquer Apple ID, usa APIs privadas da Apple: prefira uma conta separada);
   - informe o caminho do `Xcode_27.1.xip`. O xtool extrai o SDK do iOS.
3. Confira com `swift sdk list` (deve aparecer `darwin`).

### Rodar no iPhone

```sh
. ~/.local/share/swiftly/env.sh
xtool devices      # conecte o iPhone pelo USB e toque em "Confiar"
xtool dev          # compila, assina, instala e abre o app
```

Na primeira vez:
- ative o **Modo de desenvolvedor** em Ajustes > Privacidade e segurança;
- confie no desenvolvedor em Ajustes > Geral > VPN e gerenciamento de dispositivos.

Com Apple ID gratuito, o perfil de provisionamento vale 7 dias: rode `xtool dev` de novo
para renovar.

Outros comandos:

```sh
xtool dev build             # só compila o .app
xtool dev build --ipa       # gera um .ipa
xtool dev generate-xcode-project   # para abrir num Mac, se precisar
```

### Testes

O `NoxxieKit` (modelos, REST, realtime e PKCE) compila e roda testes no Linux, sem o SDK do
iOS:

```sh
./scripts/test.sh
```

O script define `NOXXIE_KIT_ONLY=1`, que tira o alvo SwiftUI do pacote, já que o Linux não
tem SwiftUI.
