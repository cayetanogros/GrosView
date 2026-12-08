# GrosView para Windows: tarea de traspaso

Este documento prepara la versión instalable de GrosView para Windows. Lo leen el usuario y Claude Code
en el PC con Windows. La conversación en la que se hizo la app de Mac no viaja con el proyecto: todo lo
necesario está aquí, en `TAREAS.md` y en el código Swift de `../mac/`, que es la implementación de referencia.

Primer mensaje para Claude en Windows:

> Lee windows/WINDOWS.md y windows/TAREAS.md enteros, y el código de mac/Sources/GrosView como
> referencia. Empieza por la primera tarea pendiente de TAREAS.md y pregúntame paso a paso lo que necesites.

## 1. Decisiones ya tomadas (no volver a preguntar)

| Tema | Decisión |
| --- | --- |
| Tecnología | App nativa de Windows: C# + WinUI 3 (Windows App SDK) sobre .NET 8. La app de Mac sigue en Swift, sin cambios. |
| Instalador | `GrosView-Setup.exe` clásico con Inno Setup 6: acceso en el menú Inicio, desinstalador, sin certificado de firma. |
| Código y compilación | Repositorio público github.com/cayetanogros/GrosView. GitHub Actions compila y prueba la app y genera `GrosView-Setup.exe` en cada cambio de `windows/` (`.github/workflows/windows.yml`). |
| Idioma de la interfaz | Español, igual que en Mac. |

Sin certificado de firma, Windows SmartScreen avisará la primera vez ("Windows protegió su PC" > "Más
información" > "Ejecutar de todas formas"). Es el equivalente al "Abrir igualmente" de macOS. Un
certificado de firma de código de pago lo evitaría; no está en el alcance.

## 2. Preferencias de trabajo del usuario

La memoria de Claude no viaja a otro equipo, así que se apuntan aquí:

- Habla en español. Respuestas cortas, sin relleno.
- Cuando el usuario tenga que decidir o hacer algo (instalar, dar permisos, elegir), pregúntalo **paso a
  paso con la ventana de preguntas**, una cosa cada vez ("Paso 1 de N"), nunca como lista en un mensaje.
- Todo texto en español empieza las frases con mayúscula. La marca se escribe "GrosView".
- La app nunca borra nada de forma definitiva ni muestra diálogos de borrado del sistema.
- Antes de dar algo por terminado: compilar, pasar los tests y probarlo.
- Si en Mac tenía un `CLAUDE.md` global (`~/.claude/CLAUDE.md`), puede copiarlo a
  `%USERPROFILE%\.claude\CLAUDE.md` en Windows para conservar sus reglas generales.

## 3. Qué es GrosView (especificación funcional)

Explorador de archivos para material visual: navegas carpetas, ves miniaturas, revisas a pantalla
completa y cribas (borras) muy rápido, todo con teclado. Referencia: `mac/Sources/GrosView/*.swift`.

### 3.1 Ventana principal

- Izquierda: sidebar en árbol. Derecha: contenido de la carpeta. Abajo: barra de opciones de vista.
  Arriba a la derecha: botón conmutador "Multiselección" (icono de círculo con check + texto).
- Título de la ventana: nombre de la carpeta; subtítulo: ruta completa.
- Al arrancar abre la carpeta personal del usuario.
- Al volver a la app desde otra (ventana activada) relee la carpeta conservando la selección
  (recoge cambios hechos fuera, p. ej. una foto editada). `Browser.refresh()`.
- Errores: un aviso "No se pudo completar la acción" con el mensaje del sistema.

### 3.2 Listado de una carpeta (`Browser.contents(of:)`)

- Sin archivos ocultos ni de sistema.
- Primero carpetas, luego archivos, en orden natural de nombre (Windows: `StrCmpLogicalW`).
- Un acceso directo/enlace simbólico/unión a carpeta cuenta como carpeta y abre su destino.
- Cada elemento guarda su fecha de modificación: forma parte de su identidad para la caché de
  miniaturas (si cambia el archivo, se regenera la miniatura).

### 3.3 Sidebar (`SidebarView.swift`, `Favorites.swift`, `Locations.swift`)

- Sección **Favoritos**: lista editable y persistente. Por defecto: carpeta personal, Escritorio,
  Documentos, Descargas, Imágenes, Vídeos.
- Sección **Ubicaciones**: nubes primero (Windows: OneDrive, Dropbox, Google Drive, iCloud Drive si
  existen) y después las unidades (fijas, extraíbles, de red). Se actualiza al conectar o quitar unidades.
- Cada fila se despliega en árbol (solo subcarpetas), cargando al desplegar.
- Al pasar el ratón por una fila aparece una estrella a la derecha: vacía = añadir a Favoritos,
  rellena = quitar de Favoritos. El menú contextual hace lo mismo.
- Arrastrar carpetas (desde el mosaico o el Explorador) a Favoritos las añade en ese punto; arrastrar
  dentro de Favoritos las reordena. Solo carpetas, sin duplicados.
- Quitar un favorito nunca toca la carpeta y se deshace con Ctrl+Z.
- **Una sola fila resaltada** aunque la misma carpeta aparezca varias veces. La identidad de fila es
  (sección, carpeta raíz de la que cuelga, ruta). Al cambiar de carpeta desde fuera del sidebar se elige
  fila así (`SidebarRowID.row`): la fila actual si ya es esa carpeta; si no, el propio favorito; si no,
  la fila dentro del árbol actual; si no, el primer favorito o la ubicación más específica que la contiene.
- Entrar en una subcarpeta desde el mosaico despliega su carpeta padre en el sidebar.

### 3.4 Contenido (`GridView.swift`, `ViewOptionsBar.swift`)

- Tres vistas: **Miniaturas**, **Detalles** (miniatura + nombre, tipo, fecha, tamaño, dimensiones) y
  **Lista** (columnas Nombre, Fecha de modificación, Tamaño, Dimensiones, Tipo; con ventana estrecha
  solo Nombre, Fecha y Tamaño).
- Barra inferior, de izquierda a derecha: contador ("N elementos" o "N de M seleccionados"); "-",
  deslizador de tamaño (64-320 px, botones de +-24) y "+"; "Bloquear cuadrícula" (las columnas llenan
  el ancho exacto); selector de vista; casilla "Azulejos" (tarjeta con fondo y borde por elemento);
  casilla "Solo miniatura" (oculta nombres). Todo se guarda entre sesiones.
- Todas las celdas de una vista tienen la misma altura, así la posición de cada elemento se calcula
  (necesario para el marco de selección): miniaturas `lado + 8 + (nombre ? 34 : 0) + (azulejos ? 12 : 0)`;
  detalles `max(lado, 96) + 16`; lista 24 px por fila con cabecera de 24 px.
- Miniaturas del sistema (Windows: `IShellItemImageFactory` o `StorageFile.GetThumbnailAsync`), con
  caché por ruta + fecha de modificación + tamaño en escalones 64/128/256/512. Carpetas: icono del sistema.
- Dimensiones de imagen leídas de la cabecera, respetando la orientación EXIF.
- Carpeta vacía: "Carpeta vacía".

### 3.5 Selección y teclado (`Browser.swift`, `KeyboardControl.swift`)

En Windows, Cmd de Mac pasa a ser Ctrl.

| Acción | Mac | Windows |
| --- | --- | --- |
| Moverse | flechas | flechas |
| Ampliar selección | Shift+flechas / Shift+clic | igual |
| Añadir o quitar uno | Cmd+clic | Ctrl+clic |
| Seleccionar todo | Cmd+A | Ctrl+A |
| Abrir | Return / doble clic | Intro / doble clic |
| Carpeta superior | Cmd+Flecha arriba | Alt+Flecha arriba (como el Explorador) |
| Pantalla completa | Espacio | Espacio |
| Cerrar visor | Espacio / Esc | Espacio / Esc |
| Mandar a la papelera | Retroceso | Supr y Retroceso |
| Deshacer | Cmd+Z | Ctrl+Z |
| Recortar | C | C |
| Añadir a Favoritos | Ctrl+Cmd+T | Ctrl+Shift+T |
| Cambiar de panel | Tab | Tab |

- Selección = conjunto de elementos + elemento enfocado (al que van teclado y visor; siempre está
  seleccionado o es nulo) + ancla para rangos con Shift.
- Flechas arriba/abajo saltan por columnas; si la última fila es más corta, abajo cae en el último.
- Flechas sin Shift dejan un solo elemento seleccionado.
- Modo **Multiselección** (botón): cada clic añade o quita sin pulsar Ctrl; clic en uno ya seleccionado
  lo quita.
- Arrastrar en zona vacía dibuja un **marco de selección** y selecciona lo que toca (con Ctrl o en modo
  multiselección, se suma a lo que había). Clic en zona vacía quita la selección (salvo con Ctrl).
- Mantener Espacio o Supr/Retroceso pulsado no repite la acción.
- Con el **sidebar enfocado**: las flechas navegan el árbol; Supr/Retroceso quita el favorito
  seleccionado (nunca borra la carpeta).
- Mientras se recorta, solo Intro (aplicar) y Esc (cancelar) hacen algo.

### 3.6 Abrir y menú contextual

- Doble clic o Intro: carpeta -> entra; imagen que se puede recortar -> herramienta de recorte;
  cualquier otro archivo -> app predeterminada.
- Clic derecho en carpeta: "Añadir a Favoritos", "Mostrar en el Explorador".
- Clic derecho en archivo: "Recortar" (si se puede), "Abrir con <app predeterminada>", submenú
  "Abrir con" (predeterminada primero, después las demás apps capaces, con icono), "Mostrar en el
  Explorador". Windows: `SHAssocEnumHandlers` para la lista; "Mostrar" con `explorer /select,`.
- Los elementos se pueden arrastrar fuera de la app como archivos.

### 3.7 Visor a pantalla completa (`Viewer.swift`)

- Ventana sin bordes que cubre la pantalla actual, fondo negro, por encima de la barra de tareas.
- Imagen: muestra al instante la miniatura en caché y luego la imagen decodificada a la resolución de
  pantalla, con orientación EXIF aplicada.
- Vídeo y audio: se reproducen solos con controles; se paran al salir o cambiar de archivo.
- Otros archivos: vista previa del sistema si existe (Windows: preview handlers) o el icono grande.
- Abajo: nombre del archivo y botón "Recortar" si aplica.
- Flechas: archivo anterior/siguiente saltando carpetas. Abrir el visor deja seleccionado solo ese archivo.
- Borrar en el visor borra el archivo mostrado y pasa al siguiente (o al anterior); si no quedan
  archivos, cierra el visor.

### 3.8 Borrar y deshacer (lo más delicado)

- Supr/Retroceso manda a la papelera **todos los archivos seleccionados** (en el visor, solo el
  mostrado). Las carpetas nunca se borran.
- **Nunca** se borra de forma definitiva ni aparece un diálogo del sistema.
- La vista se actualiza al instante y los movimientos a la papelera se hacen en cola, uno tras otro, en
  segundo plano: se puede borrar tan rápido como se pulse, sin perder pulsaciones.
- Ctrl+Z deshace el último cambio (un borrado entero, quitar un favorito o un recorte), en orden
  inverso; espera a que termine la cola. Los archivos vuelven a su carpeta y posición, seleccionados.
- Si algo falla al final, el archivo reaparece en la vista y sale el aviso de error.
- Windows: Papelera de reciclaje con `IFileOperation` (`FOFX_RECYCLEONDELETE | FOF_NOCONFIRMATION |
  FOF_NOERRORUI | FOF_SILENT`) y un `IFileOperationProgressSink` para obtener la ruta del elemento ya
  en la papelera (`PostDeleteItem`, `psiNewlyCreated`), necesaria para deshacer.
  **Atención**: en unidades sin papelera (red, algunas extraíbles) Windows borraría para siempre.
  Detectarlo antes (o si `psiNewlyCreated` llega nulo) y en ese caso mover o copiar el archivo a una
  carpeta propia, p. ej. `%LOCALAPPDATA%\GrosView\Papelera`, igual que hace la versión de Mac.
- Versión de Mac, como referencia (`Browser.trash`): intenta la papelera del sistema; si el proveedor
  de nube la rechaza, mueve el archivo a la papelera; si también lo rechaza (Dropbox: "función no
  compatible"), lo **copia** a la papelera y solo después borra el original (si borrar falla, quita la
  copia). Reintenta dos veces. Al deshacer, si mover de vuelta falla, copia de vuelta. Los nombres
  libres en la papelera se buscan probando ("foto.jpg", "foto 2.jpg"...), no listando la carpeta.

### 3.9 Recorte (`Crop.swift`)

- Recorte libre: marco con 8 tiradores (esquinas y lados) y arrastre desde dentro para moverlo;
  tamaño mínimo 2 % por lado; fuera del marco se oscurece; líneas de tercios.
- Intro o botón "Recortar" aplican; Esc o "Cancelar" salen sin cambios.
- Sobrescribe el original en su mismo formato, conservando los metadatos, con la orientación EXIF ya
  aplicada a los píxeles (orientación = 1) y calidad JPEG 0,95. El marco se expresa normalizado (0-1)
  sobre la imagen tal como se ve.
- Antes de escribir guarda una copia del original en temporal: Ctrl+Z la devuelve.
- Solo formatos que el sistema sabe escribir; RAW y GIF animados no. Windows: WIC /
  `Windows.Graphics.Imaging` (`BitmapEncoder.CreateForTranscodingAsync` conserva metadatos).

### 3.10 Lo que NO se porta

- La pantalla de permisos del primer arranque (`PermissionsView.swift`): es de la privacidad de macOS;
  Windows no la necesita.
- La versión demo que se graba sola (`Demo.swift`, `mac/build-demo.sh`) y el proyecto de vídeo (`video/`).
- La firma con certificado local (`mac/setup-signing.sh`).

## 4. Arquitectura propuesta

```
windows/
  GrosView.sln
  src/GrosView.Core/        biblioteca: modelo sin interfaz (Browser, Favorites, SidebarRowId,
                            Crop geometry + escritura, Locations, FileInfo, cola de papelera)
  src/GrosView.App/         WinUI 3: MainWindow, Sidebar (TreeView), Grid (ItemsRepeater con layout
                            propio de alturas fijas), barra inferior, ViewerWindow, CropOverlay,
                            KeyboardRouter, ThumbnailService
  tests/GrosView.Tests/     xUnit: los mismos comportamientos que los tests de Mac
  installer/GrosView.iss    Inno Setup
  build.ps1                 publicar + compilar instalador
```

- MVVM con CommunityToolkit.Mvvm. El modelo (`Browser`) no conoce la interfaz, como en Mac.
- Teclado: un único enrutador en la ventana (`PreviewKeyDown`), igual que `KeyboardControl.swift`.
- Visor: `AppWindow` con `AppWindowPresenterKind.FullScreen`.
- Ajustes y favoritos: JSON en `%LOCALAPPDATA%\GrosView\`.
- Registro de errores: solo códigos, sin nombres de archivo.

## 5. Tareas

Los pasos para preparar el PC y las fases de desarrollo, con su criterio de "hecho", están en
`TAREAS.md`, como casillas para marcar.

## 6. Icono e instalador

Icono: generar `GrosView.ico` (16, 24, 32, 48, 64, 128, 256 px) a partir de `logo.jpeg` con las
esquinas redondeadas.

Instalador: publicar autocontenido (`dotnet publish -c Release -r win-x64 --self-contained true
-p:WindowsPackageType=None -p:WindowsAppSDKSelfContained=true`) para que no haga falta instalar .NET,
y empaquetarlo con Inno Setup en una instalación por usuario (`%LOCALAPPDATA%\Programs\GrosView`, sin
pedir permisos de administrador).

## 7. Tests a portar

Los 33 tests de `mac/Tests/GrosViewTests/BrowserTests.swift`, mismo comportamiento en xUnit:

1. Lista carpetas primero y luego archivos por nombre.
2. Las flechas del mosaico se mueven por elemento y por fila.
3. Borrar selecciona el siguiente y deshacer devuelve archivo, posición y selección.
4. El visor salta carpetas y se cierra cuando no quedan archivos.
5. Las carpetas nunca se borran.
6. Deshacer desde otra carpeta vuelve a la carpeta del archivo.
7. Entrar en una carpeta despliega su padre en el sidebar; subir vuelve a seleccionarla.
8. Los favoritos empiezan con las carpetas estándar.
9. Los favoritos aceptan solo carpetas, una vez cada una, y se guardan.
10. Los favoritos se reordenan y se guardan.
11. Quitar un favorito no toca la carpeta y deshacer lo devuelve a su sitio.
12. Deshacer revierte borrados y favoritos quitados en orden inverso.
13. Añadir a Favoritos toma la carpeta seleccionada o, si no, la actual.
14. Un enlace a carpeta se lista como carpeta y abre su destino.
15. Las carpetas de nube muestran el nombre del proveedor.
16. Ctrl+clic añade y quita; clic normal selecciona uno.
17. El modo multiselección alterna sin Ctrl.
18. Shift selecciona un rango desde el ancla.
19. Shift+flechas amplía; flechas sin Shift dejan uno.
20. Seleccionar todo, quitar selección y marco de selección.
21. Borrar una selección manda solo sus archivos; un deshacer los devuelve todos.
22. Abrir el visor deja seleccionado solo el archivo enfocado.
23. Releer la carpeta recoge cambios externos y conserva la selección.
24. El marco de recorte se queda dentro de la imagen y por encima del mínimo.
25. Recortar sobrescribe la imagen y deshacer devuelve el original.
26. Recortar una foto girada trabaja sobre lo que se ve y la guarda derecha.
27. Solo se recortan imágenes que se pueden volver a escribir.
28. Abrir una imagen inicia el recorte en vez de otra app.
29. Borrados rápidos van todos a la papelera, en orden, sin perder ninguno.
30. Deshacer justo después de borrar espera al movimiento y lo revierte.
31. Mover a la papelera elige un nombre libre.
32. El sidebar resalta una sola fila para una carpeta que aparece dos veces.
33. Copiar a la papelera conserva el contenido y quita el original.
