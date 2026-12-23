# Planey

App de iOS para seguir tus vuelos, de uso personal. Diseño, nombre e iconos propios.

- **Vuelos desde Gmail**: lee los correos en el iPhone (datos schema.org, texto, PDF, Wallet e imágenes) y recupera el histórico.
- **Tiempo real**: estado, retrasos, terminal, puerta, cinta de equipaje y avión entrante.
- **Mapa en vivo** con la posición ADS-B del avión, también antes de que venga a buscarte.
- **Conexiones**: riesgo, billetes separados y tiempo útil si sales del aeropuerto.
- **Hora de salir** desde tu ubicación, calculada al abrir la app.
- **Tarjetas de embarque** sin conexión.
- **Tiempo** en origen y destino con avisos y el parte oficial (TAF).
- **Pasaporte**: resumen anual, destinos, km y horas.
- **Live Activities**, Dynamic Island y widget.
- **Perfil** propio, sincronizado por iCloud.

## Estructura

| Carpeta | Contenido |
|---|---|
| `Packages/PlaneyCore` | Lógica pura con tests; también compila en Linux |
| `App`, `Widgets`, `Shared` | SwiftUI, SwiftData, ActivityKit y WidgetKit |
| `worker` | Cloudflare Worker: vigila los vuelos y envía los push |

## Puesta en marcha

1. **Proyecto** (Mac con Xcode 16 o posterior):
   ```sh
   brew install xcodegen
   cp Config/Local.example.xcconfig Config/Local.xcconfig   # y rellénalo
   xcodegen generate && open Planey.xcodeproj
   ```
2. **Gmail**: en [Google Cloud](https://console.cloud.google.com) crea un proyecto, activa *Gmail API* y crea un cliente OAuth de tipo **iOS** con tu bundle ID. Copia el ID en `GOOGLE_CLIENT_ID`. Pasa la app de *Testing* a *In production*: en *Testing* el acceso caduca a los pocos días. Al conectar verás el aviso de app no verificada, normal en uso personal.
3. **Datos de vuelo**: clave gratuita de AeroDataBox. Se introduce en la app, en *Perfil → Datos de vuelo y avisos*, y se guarda en el llavero.
4. **Avisos con la app cerrada** (opcional):
   ```sh
   cd worker && npm ci
   npx wrangler d1 create planey                     # pega el id en wrangler.toml
   npx wrangler d1 migrations apply planey --remote
   npx wrangler secret put APP_SECRET                # openssl rand -hex 32
   npx wrangler secret put FLIGHT_API_KEY
   npx wrangler secret put APNS_PRIVATE_KEY          # contenido del .p8 de Apple
   npx wrangler deploy
   ```
   Rellena también `APNS_TOPIC` (el bundle ID), `APNS_KEY_ID` y `APNS_TEAM_ID`. Después elige *Mi Worker* en la app.

## Privacidad

El correo no sale del iPhone. El Worker solo conoce número de vuelo, fecha, ruta y los tokens de push, y borra cada vuelo al terminar. Claves y tokens viven en el llavero.

## Cuota

Cada consulta de vuelo gasta 2 unidades y un vuelo completo, unas 30 consultas más las del avión entrante. `MONTHLY_UNITS` impide pasarse. La posición en el mapa y el tiempo no gastan cuota.

## Tests

```sh
swift test --package-path Packages/PlaneyCore
cd worker && npm ci && npm run check && npm test
```

## Datos

Aeropuertos: [OurAirports](https://ourairports.com/data/) (dominio público). Tiempo: [Open-Meteo](https://open-meteo.com) (CC BY 4.0). Posición de los aviones: [adsb.lol](https://adsb.lol) (ODbL).
