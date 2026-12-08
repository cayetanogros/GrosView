# Tareas: GrosView para Windows

Marca cada casilla al terminarla (`[x]`). Qué hace la app y cómo se porta: `WINDOWS.md`.

## A. En el Mac, antes de llevar la carpeta

- [x] Copiar la carpeta `Grosview` entera al PC con Windows (USB, Dropbox o Google Drive).
      Para ahorrar espacio se pueden dejar fuera `mac/.build`, `mac/.build-demo` y `mac/build`
      (compilados de Mac, se regeneran) y `video/` (el vídeo no hace falta en Windows).

## B. Preparar el PC con Windows

- [x] Windows 10 (1809 o posterior) o Windows 11, de 64 bits.
- [x] Instalar Visual Studio 2022 Community con la carga de trabajo "Desarrollo de aplicaciones WinUI"
      (incluye .NET 8 y Windows App SDK).
- [x] Instalar Inno Setup 6: https://jrsoftware.org/isdl.php
- [x] Instalar Git for Windows y después Claude Code para Windows.
- [x] (Opcional) Copiar el `CLAUDE.md` global del Mac (`~/.claude/CLAUDE.md`) a
      `%USERPROFILE%\.claude\CLAUDE.md`. (No se copia: las preferencias están en `WINDOWS.md` sección 2.)
- [x] Abrir Claude Code en la carpeta `Grosview` y pegar este primer mensaje:

      Lee windows/WINDOWS.md y windows/TAREAS.md enteros, y el código de mac/Sources/GrosView como
      referencia. Empieza por la primera tarea pendiente de TAREAS.md y pregúntame paso a paso lo que
      necesites.

## C. Desarrollo

Cada fase termina compilando, con los tests en verde y probada en la app. Todo el código nuevo va en
`windows/`.

- [x] **Fase 0. Esqueleto.** Solución `GrosView.sln` con `GrosView.Core`, `GrosView.App` (WinUI 3) y
      `GrosView.Tests` (xUnit). Hecha cuando `dotnet build` funciona y la ventana se abre.
      Compilar y probar: `dotnet build GrosView.sln -p:Platform=x64` y `dotnet test GrosView.sln -p:Platform=x64`.
- [x] **Fase 1. Modelo y tests.** Navegación, selección, favoritos, cola de papelera, deshacer,
      geometría del recorte. Hecha cuando los 33 tests de `WINDOWS.md` sección 7 están en verde.
      (33 + 1 extra de la Papelera de reciclaje, en `windows/tests/GrosView.Tests/BrowserTests.cs`.)
- [x] **Fase 2. Ventana principal.** Sidebar (Favoritos y Ubicaciones), contenido en las tres vistas y
      barra inferior. Hecha cuando se navegan carpetas y se cambian las vistas y opciones.
      Probar sin ratón: `scripts/run.ps1` compila y abre; `scripts/ui.ps1` pulsa controles;
      `scripts/shot.ps1` hace captura. Pendiente de probar a mano: el aviso de error y el refresco al
      volver a la ventana. Mientras no haya visor (fase 4), abrir una imagen lo cierra al momento.
- [x] **Fase 3. Selección y teclado.** Ctrl+clic, Shift, Ctrl+A, multiselección, marco de selección,
      foco entre paneles. Hecha cuando funciona toda la tabla de teclas de `WINDOWS.md` 3.5.
      Hecho y probado: flechas, Shift+flechas, Ctrl+A, Intro, Alt+Arriba, Tab, Ctrl+Shift+T, Ctrl+Z
      (favoritos), Supr en el sidebar, Ctrl+clic, Shift+clic, Multiselección y marco (también en Lista).
      Las teclas van en `MainWindow.HandleKey`. Quedan para su fase: Espacio y Esc (4), Supr y
      Retroceso en el contenido (5), C (6). Probar teclas: `scripts/ui.ps1 key "Ctrl+A"`.
- [x] **Fase 4. Visor a pantalla completa.** Imágenes, vídeo y audio, flechas, Espacio y Esc.
      `ViewerWindow.cs`: ventana aparte con el presentador de pantalla completa, en la pantalla de la
      ventana principal. Fotos reducidas a la pantalla con la orientación EXIF; vídeo y audio con
      `MediaPlayerElement`; otros archivos con la vista previa del shell (o su icono). Probado con fotos
      generadas (una girada por EXIF), .txt, .wav y .mp4. Hasta la Fase 6, abrir una imagen que se
      puede recortar la abre en el visor sin el marco (`CancelCrop` provisional en `OnBrowserChanged`).
      `GrosView.exe <carpeta>` abre esa carpeta (`scripts/run.ps1 -Folder`); `scripts/screen.ps1`
      captura la pantalla entera.
- [x] **Fase 5. Papelera y deshacer.** Cola en segundo plano, Papelera de reciclaje, alternativas sin
      borrado definitivo. Hecha cuando se pueden borrar 20 fotos seguidas y deshacerlas, y en una unidad
      de red nada se borra para siempre.
      Probado con fotos generadas en el scratchpad: 20 borradas seguidas (sueltas, 3 a la vez y 12 en el
      visor con Supr y Retroceso; el visor avanza y se cierra con la última), todas en la Papelera de
      reciclaje sin diálogos; 18 Ctrl+Z las devuelven en su sitio. Por `\\localhost\C$\...` (red) van a
      `%LOCALAPPDATA%\GrosView\Papelera` y Ctrl+Z las devuelve. Los archivos en camino a la papelera no
      reaparecen al releer la carpeta (al cerrarse el visor la ventana se reactiva y relee). Las tareas
      sin esperar de las teclas (`MainWindow.Run`) dejan sus errores en `errores.log`.
- [x] **Fase 6. Recorte.** Hecha cuando se recorta una foto girada de móvil, queda derecha y Ctrl+Z
      devuelve el original.
      El marco va en `ViewerWindow` (bandas oscuras, tercios, 8 tiradores, mover desde dentro; margen
      alrededor para que la barra no tape el tirador de abajo). Probado: C, Intro y el botón "Recortar"
      lo abren (C sobre un .txt no hace nada); Supr, Retroceso y flechas no hacen nada mientras se
      recorta; "Cancelar" y Esc salen sin tocar el archivo. La foto con EXIF 6 quedó derecha
      (orientación 1, recortada como se veía) y Ctrl+Z la devolvió idéntica byte a byte. Arreglado de
      paso: una celda en pantalla no recargaba su miniatura si el archivo cambiaba (fallo de la Fase 2).
      `ui.ps1 -Screen` arrastra en coordenadas de pantalla (para el visor).
      Pendiente de la Fase 1: el recorte usa `CreateForTranscodingAsync` (conserva metadatos), que no
      deja fijar la calidad JPEG 0,95 (Windows usa 0,9 por defecto). Revisar con WIC si se nota.
- [x] **Fase 7. Menú contextual y arrastrar.** Recortar, "Abrir con", "Mostrar en el Explorador",
      arrastrar a Favoritos y fuera de la app.
      Probado: menú de foto, PDF y carpeta ("Añadir a Favoritos" gris si ya lo es). "Abrir con" lista las
      apps recomendadas con icono, la predeterminada primero aunque Windows la dé después (Chrome para PDF
      salía tras Edge) o no la dé (se añade con el nombre e icono de `AssocQueryString`), y termina en
      "Elegir otra aplicación…" (selector de Windows). "Mostrar en el Explorador" abre la carpeta con el
      archivo marcado. Arrastrar un archivo al Explorador lo mueve y la cuadrícula lo quita (el
      Explorador mueve después de acabar el arrastre: se relee a los 0, 0,5, 1,5 y 3 s). Carpetas de la
      cuadrícula y del Explorador se añaden a Favoritos donde marca la línea; un favorito se reordena.
      Arreglado: las celdas no tienen DataContext (el arrastre se cancelaba); la lista interna del
      TreeView se quedaba los DragOver (ahora los recoge una rejilla que lo envuelve, `SidebarDropArea`);
      si DragEnter no acepta, WinUI no manda DragOver (se acepta ya al entrar).
      Para probar arrastres: `ui.ps1 drag` (pasos de ±1 px; con pasos de 0 px WinUI no arranca el
      arrastre) y ventanas sin solaparse; una captura a mitad de arrastre a veces lo cancela.
- [x] **Fase 8. Icono e instalador.** `GrosView.ico` desde `logo.jpeg` y `GrosView-Setup.exe` con
      Inno Setup. Hecha cuando instala, arranca desde el menú Inicio y se desinstala.
      `.\build.ps1` publica autocontenido en `dist\publish` y compila `installer\GrosView.iss` en
      `dist\GrosView-Setup.exe` (unos 42 MB). La versión sale de `<Version>` en `GrosView.App.csproj`.
      Probado: asistente en español, instala en `%LOCALAPPDATA%\Programs\GrosView` sin administrador,
      acceso en el menú Inicio (el del escritorio es opcional), arranca; reinstalar con la app abierta
      la cierra y actualiza; desinstalar quita carpeta, acceso y entrada de "Aplicaciones" y conserva
      favoritos y ajustes (`%LOCALAPPDATA%\GrosView`).
      Arreglado al probar la app instalada: los favoritos de primer nivel no se abrían al pulsarlos
      (su `CanDrag` para reordenar se queda con el clic, y `Tapped` se pierde si el ratón se mueve unos
      píxeles). Ahora `Sidebar` abre la fila al soltar el botón sobre la misma fila (PointerPressed y
      PointerReleased), salvo que empiece un arrastre. Probado con clics que mueven 4–10 px.
      Ojo: en PCs con el Control inteligente de aplicaciones de Windows 11 activado, las DLL sin firmar
      se bloquean y la app no arranca (sin opción de "Ejecutar de todas formas"). En el PC de desarrollo
      se desactivó. Para otros usuarios haría falta firma de código (p. ej. Azure Trusted Signing).
- [ ] **Fase 9. Repaso final.** Recorrer la sección 3 de `WINDOWS.md` punto por punto en la app instalada.
