# noxxie-mobile

Clientes nativos do [noxxie](https://github.com/gabrielmelogm/noxxie) para celular. Os dois
falam com a mesma API do desktop: mesmas contas, servidores, canais e salas de voz.

| App | Pasta | Stack | Detalhes |
|---|---|---|---|
| iPhone | [`apps/ios`](apps/ios) | Swift e SwiftUI, com [xtool](https://github.com/xtool-org/xtool) no Linux | [README](apps/ios/README.md) |
| Android | [`apps/android`](apps/android) | Kotlin e Jetpack Compose | [MAPA](apps/android/MAPA.md) |

## Estrutura

```
apps/
  ios/          app do iPhone (pacote SwiftPM, NoxxieKit testável no Linux)
  android/      app Android (Gradle: :api em Kotlin puro e :app em Compose)
.github/
  workflows/    ios.yml e android.yml, cada um roda só quando a sua pasta muda
```

## Comandos

Cada app é um projeto independente; rode os comandos de dentro da pasta dele.

```sh
# iPhone
cd apps/ios
./scripts/setup.sh     # configura o xtool (uma vez)
./scripts/test.sh      # testes do NoxxieKit

# Android
cd apps/android
./gradlew :api:test            # testes do módulo :api
./gradlew :app:assembleDebug   # APK de desenvolvimento
```
