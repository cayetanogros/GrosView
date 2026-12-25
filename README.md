<p align="center">
  <img src="docs/logo.png" width="128" alt="Logo de GrosView">
</p>

<h1 align="center">GrosView</h1>

<p align="center">
  Revisa y criba tus fotos y vídeos a toda velocidad, sin salir del teclado.<br>
  Para macOS y Windows.
</p>

<p align="center">
  <a href="https://github.com/cayetanogros/GrosView/releases/latest/download/GrosView.dmg"><b>Descargar para macOS</b></a> ·
  <a href="https://github.com/cayetanogros/GrosView/releases/latest/download/GrosView-Setup.exe"><b>Descargar para Windows</b></a> ·
  <a href="docs/GrosView-es.mp4">Vídeo</a> (<a href="docs/GrosView-en.mp4">English</a>) ·
  <a href="#atajos-de-teclado">Atajos</a> ·
  <a href="#compilar">Compilar</a>
</p>

<p align="center">
  <a href="docs/GrosView-es.mp4">
    <img src="docs/grosview.gif" width="720" alt="Vídeo de presentación de GrosView">
  </a>
  <br>
  <sub>Haz clic para ver el vídeo completo, con sonido (50 s). <a href="docs/GrosView-en.mp4">Watch it in English</a>.</sub>
</p>

## Qué es

GrosView es un explorador de archivos pensado para material visual. Navegas por tus carpetas, ves las
fotos y los vídeos como miniaturas, los revisas a pantalla completa y te quedas con los buenos, todo con
unas pocas teclas y sin abrir otras aplicaciones.

- **Carpetas a un clic.** Sidebar en árbol con Favoritos editables (la estrella al pasar el ratón añade
  o quita) y las nubes: Dropbox, Google Drive, iCloud Drive u OneDrive, además de los discos.
- **Mosaico a tu medida.** Tamaño de miniaturas, vistas de miniaturas, detalles y lista, cuadrícula
  bloqueada, azulejos y modo "solo miniatura".
- **Pantalla completa.** Espacio para ver la foto o el vídeo; las flechas pasan al siguiente.
- **Criba sin miedo.** Retroceso (o Supr en Windows) manda a la papelera al instante, tan rápido como
  pulses; nunca se borra nada para siempre y Cmd/Ctrl+Z lo devuelve todo a su sitio.
- **Ordena sin salir de la app (macOS).** Arrastra fotos a cualquier carpeta del mosaico o del sidebar
  para moverlas (con Cmd se copian), crea carpetas nuevas y salta a cualquier carpeta de la ruta en la
  cabecera. Nunca se reemplaza un archivo y Cmd+Z lo deshace. También puedes arrastrar toda la selección
  a Finder, al Escritorio o a otra app, como WhatsApp Web.
- **Menú del botón derecho (macOS).** Girar a izquierda o derecha, renombrar y mover a la papelera.
- **Siempre al día (macOS).** Lo que cambias en Finder se ve al momento en el sidebar y el mosaico.
- **Selección múltiple.** Cmd/Ctrl+clic, Shift para rangos, marco de selección y botón "Multiselección"
  para elegir con el ratón sin pulsar teclas.
- **En castellano y en inglés (macOS).** La app sale en el idioma del Mac; si no es ninguno de los dos, en inglés.
- **Recorte en la propia app.** Doble clic en una imagen, ajusta el marco e Intro. Conserva el formato y
  los metadatos, deja derechas las fotos giradas del móvil y se deshace con Cmd/Ctrl+Z.

<table>
  <tr>
    <td><img src="docs/capturas/mosaico.jpg" alt="Mosaico de miniaturas"></td>
    <td><img src="docs/capturas/seleccion.jpg" alt="Selección con el marco"></td>
    <td><img src="docs/capturas/recorte.jpg" alt="Recorte dentro de la app"></td>
  </tr>
  <tr>
    <td align="center"><sub>Mosaico</sub></td>
    <td align="center"><sub>Selección con el marco</sub></td>
    <td align="center"><sub>Recorte</sub></td>
  </tr>
</table>

## Descargar e instalar

Los enlaces de la tabla descargan siempre la última versión. Las anteriores están en [Releases](https://github.com/cayetanogros/GrosView/releases).

| Sistema | Archivo | Instalación |
| --- | --- | --- |
| macOS 14 o posterior, Mac con chip Apple (M1 o posterior) | [`GrosView.dmg`](https://github.com/cayetanogros/GrosView/releases/latest/download/GrosView.dmg) | Abre el .dmg y arrastra GrosView a Aplicaciones. Antes de abrirla por primera vez, quita la marca de cuarentena: ver [Si macOS no deja abrirla](#si-macos-no-deja-abrirla). |
| Windows 10 (1809) o 11, 64 bits | [`GrosView-Setup.exe`](https://github.com/cayetanogros/GrosView/releases/latest/download/GrosView-Setup.exe) | Doble clic y sigue el asistente; no pide permisos de administrador. SmartScreen avisa la primera vez: "Más información" > "Ejecutar de todas formas". |

### Si macOS no deja abrirla

GrosView no está firmada con un certificado de Apple Developer ni notarizada por Apple. Al descargarla, el
navegador le pone la marca de cuarentena y macOS la bloquea la primera vez: avisa de que Apple no ha podido
verificarla y propone moverla a la papelera. La app no está dañada; basta con quitarle esa marca.

Después de arrastrarla a Aplicaciones y antes de abrirla, abre Terminal (Aplicaciones > Utilidades), pega
esta línea y pulsa Intro:

```sh
xattr -dr com.apple.quarantine /Applications/GrosView.app
```

Ya se abre con doble clic. El comando solo quita la marca a GrosView: no desactiva Gatekeeper ni cambia ningún
ajuste del Mac. Repítelo cada vez que descargues una versión nueva y, si guardaste la app en otra carpeta,
cambia la ruta.

Sin Terminal: intenta abrirla, cierra el aviso sin mandarla a la papelera y ve a Ajustes del Sistema >
Privacidad y seguridad > "Abrir igualmente".

## Atajos de teclado

| Acción | macOS | Windows |
| --- | --- | --- |
| Moverse | Flechas | Flechas |
| Ampliar la selección | Shift+flechas / Shift+clic | Shift+flechas / Shift+clic |
| Añadir o quitar uno | Cmd+clic | Ctrl+clic |
| Seleccionar todo | Cmd+A | Ctrl+A |
| Abrir | Intro / doble clic | Intro / doble clic |
| Carpeta superior | Cmd+Flecha arriba | Alt+Flecha arriba |
| Pantalla completa | Espacio | Espacio |
| Cerrar el visor | Espacio / Esc | Espacio / Esc |
| Mandar a la papelera | Retroceso | Supr o Retroceso |
| Deshacer | Cmd+Z | Ctrl+Z |
| Recortar | C / doble clic | C / doble clic |
| Añadir a Favoritos | Ctrl+Cmd+T | Ctrl+Shift+T |
| Nueva carpeta | Shift+Cmd+N | - |
| Copiar al arrastrar dentro de la app, en vez de mover | Cmd u Opción al soltar | - |
| Cambiar de panel | Tab | Tab |

## Compilar

[![Windows](https://github.com/cayetanogros/GrosView/actions/workflows/windows.yml/badge.svg)](https://github.com/cayetanogros/GrosView/actions/workflows/windows.yml)

### macOS (`mac/`)

Swift 6.3 con las Command Line Tools de Xcode; no hace falta Xcode.

```sh
cd mac
./test.sh        # tests
./build-app.sh   # build/GrosView.app
./make-dmg.sh    # build/GrosView-<versión>.dmg y build/GrosView.dmg
```

Sube los dos .dmg a cada release: el enlace de descarga directa usa `GrosView.dmg`.

`./setup-signing.sh` (una sola vez) crea un certificado local para que macOS conserve los permisos de la
app entre compilaciones.

### Windows (`windows/`)

C# con WinUI 3 sobre .NET 8. Requiere Visual Studio 2022 con "Desarrollo de aplicaciones WinUI" e
Inno Setup 6.

```powershell
cd windows
dotnet test GrosView.sln -p:Platform=x64   # tests
.\build.ps1                                # dist\GrosView-Setup.exe
```

No hace falta un PC con Windows para obtener el instalador: GitHub Actions lo compila en cada cambio de
`windows/` y lo deja para descargar en la pestaña [Actions](https://github.com/cayetanogros/GrosView/actions/workflows/windows.yml).

## Estructura

```
mac/       App de macOS (SwiftUI): código, tests y scripts de compilación
windows/   App de Windows (WinUI 3): solución, tests, instalador y su especificación (WINDOWS.md)
docs/      Logo, vídeos de presentación y capturas de esta página
logo.jpeg  Logo original, del que salen los iconos de las dos apps
```

## Créditos

Las fotos de la demostración son de dominio público (CC0), de [Openverse](https://openverse.org)
(StockSnap y Wikimedia Commons). La música del vídeo está
sintetizada para él.
