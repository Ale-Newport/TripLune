# Instalar en un iPhone y distribuir con TestFlight

> Nada de esto se ha subido a App Store Connect: los pasos que registran identificadores o suben builds modifican tu
> cuenta de Apple y deben lanzarse con tu confirmación. Lo verificado en este repositorio es que el proyecto compila
> para dispositivo en Release (ver `STATUS.md`).

## 0. Requisitos

- Xcode 27.2+, cuenta del Apple Developer Program. Equipo detectado en este Mac: **SM3MGV3PY8** (ya configurado en
  `ios/project.yml` → `DEVELOPMENT_TEAM`).
- Identificadores usados:
  - App: `com.alejandronewport.triplune` — capacidades: Sign in with Apple, App Groups
    (`group.com.alejandronewport.triplune`), Push Notifications.
  - Widgets: `com.alejandronewport.triplune.widgets` — App Groups.
- Backend accesible desde el iPhone por HTTPS (un iPhone no ve `127.0.0.1` de tu Mac). Opciones:
  1. Desarrollo en la misma Wi-Fi: arranca la API con `HOST=0.0.0.0 make api` y en la app
     *Perfil → Conexión* usa `http://<IP-de-tu-Mac>:8000` (ATS permite redes locales).
  2. Despliegue: cualquier host de contenedores con PostgreSQL y Redis gestionados; `TRIPLUNE_ENV=production`,
     secretos en el gestor del proveedor, `TRIPLUNE_ALLOW_DEV_LOGIN=false`.
  3. Para builds de TestFlight, fija la URL por defecto: `TRIPLUNE_API_BASE_URL` en `ios/project.yml`
     (o en *Build Settings*) → `https:/$()/api.tudominio.com`.

## 1. Probar en tu iPhone (sin TestFlight)

```bash
cd ios && xcodegen generate && open TripLune.xcodeproj
```

1. Conecta el iPhone, actívale el *Modo desarrollador* (Ajustes → Privacidad y seguridad).
2. En Xcode elige el destino del iPhone y pulsa *Run*. La firma automática crea los perfiles la primera vez
   (registra los App IDs anteriores en tu cuenta).
3. En el iPhone: *Ajustes → General → VPN y gestión de dispositivos* si pide confiar en el desarrollador.

## 2. Archivar y subir a TestFlight

### 2.1 App Store Connect (una vez)
1. https://appstoreconnect.apple.com → *Apps* → **+** → nueva app iOS con el bundle `com.alejandronewport.triplune`,
   SKU p. ej. `triplune-ios`, idioma principal Español o Inglés.
2. Rellena *App Privacy* coherente con `ios/TripLune/PrivacyInfo.xcprivacy` (email y contenido del usuario para
   funcionalidad; ubicación aproximada no vinculada; sin tracking).
3. (Opcional, para CLI) crea una **API key** de App Store Connect con rol *App Manager* y descarga el `.p8`.

### 2.2 Build y subida desde la terminal

```bash
cd ios
xcodegen generate
# Incrementa el build en cada subida
agvtool new-version -all $(($(agvtool what-version -terse) + 1)) 2>/dev/null || sed -i '' 's/CURRENT_PROJECT_VERSION: "[0-9]*"/CURRENT_PROJECT_VERSION: "2"/' project.yml

# TRIPLUNE_API_BASE_URL: URL del backend alojado (Release no lleva ninguna por defecto; Debug usa 127.0.0.1)
xcodebuild -project TripLune.xcodeproj -scheme TripLune -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/TripLune.xcarchive \
  -allowProvisioningUpdates archive TRIPLUNE_API_BASE_URL=https://<servicio>.onrender.com

# Opción A: exportar .ipa y subir con Transporter (app gratuita de Apple)
xcodebuild -exportArchive -archivePath build/TripLune.xcarchive \
  -exportOptionsPlist ExportOptions.plist -exportPath build/export -allowProvisioningUpdates

# Opción B: subir directamente (cambia <destination> a "upload" en ExportOptions.plist) con la API key
xcodebuild -exportArchive -archivePath build/TripLune.xcarchive -exportOptionsPlist ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates \
  -authenticationKeyPath ~/AuthKey_XXXXXXXXXX.p8 -authenticationKeyID XXXXXXXXXX \
  -authenticationKeyIssuerID 00000000-0000-0000-0000-000000000000
```

Alternativa gráfica: Xcode → *Product → Archive* → *Distribute App* → *App Store Connect* → *Upload*.

### 2.3 TestFlight
1. Cuando el build termine de procesarse (5–30 min), *TestFlight → Internal Testing* → añade testers.
2. Cumplimiento de exportación: la app declara `ITSAppUsesNonExemptEncryption = false` (sólo HTTPS estándar).
3. Para *External Testing* hace falta revisión beta: notas de prueba, cuenta demo (usa el login con Apple o crea un
   usuario de prueba en tu backend) y explicación de los permisos.

## 3. Lista de comprobación antes de subir

- [ ] Backend de producción con HTTPS y `TRIPLUNE_ENV=production` (desactiva `/docs` y el login de desarrollo).
- [ ] `TRIPLUNE_API_BASE_URL` apuntando a producción (argumento del `archive`; ver 2.2).
- [ ] `aps-environment` → `production` en `TripLune/TripLune.entitlements` para builds de distribución (Xcode lo
      ajusta al exportar con firma automática) y clave APNs en el backend.
- [ ] Textos de permisos revisados (Info.plist) y traducciones ES/EN.
- [ ] Capturas de pantalla (6,9" y 6,3") y descripción en App Store Connect.
- [ ] Clave de proveedores comerciales en modo producción sólo cuando haya acuerdos firmados.
- [ ] Ficha de la App Store: textos, política de privacidad y capturas en [app-store/](app-store/LISTING.md).
