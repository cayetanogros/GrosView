# Tareas: GrosView para Windows

Marca cada casilla al terminarla (`[x]`). Qué hace la app y cómo se porta: `WINDOWS.md`.

## A. En el Mac, antes de llevar la carpeta

- [ ] Copiar la carpeta `Grosview` entera al PC con Windows (USB, Dropbox o Google Drive).
      Para ahorrar espacio se pueden dejar fuera `mac/.build`, `mac/.build-demo` y `mac/build`
      (compilados de Mac, se regeneran) y `video/` (el vídeo no hace falta en Windows).

## B. Preparar el PC con Windows

- [ ] Windows 10 (1809 o posterior) o Windows 11, de 64 bits.
- [ ] Instalar Visual Studio 2022 Community con la carga de trabajo "Desarrollo de aplicaciones WinUI"
      (incluye .NET 8 y Windows App SDK).
- [ ] Instalar Inno Setup 6: https://jrsoftware.org/isdl.php
- [ ] Instalar Git for Windows y después Claude Code para Windows.
- [ ] (Opcional) Copiar el `CLAUDE.md` global del Mac (`~/.claude/CLAUDE.md`) a
      `%USERPROFILE%\.claude\CLAUDE.md`.
- [ ] Abrir Claude Code en la carpeta `Grosview` y pegar este primer mensaje:

      Lee windows/WINDOWS.md y windows/TAREAS.md enteros, y el código de mac/Sources/GrosView como
      referencia. Empieza por la primera tarea pendiente de TAREAS.md y pregúntame paso a paso lo que
      necesites.

## C. Desarrollo

Cada fase termina compilando, con los tests en verde y probada en la app. Todo el código nuevo va en
`windows/`.

- [ ] **Fase 0. Esqueleto.** Solución `GrosView.sln` con `GrosView.Core`, `GrosView.App` (WinUI 3) y
      `GrosView.Tests` (xUnit). Hecha cuando `dotnet build` funciona y la ventana se abre.
- [ ] **Fase 1. Modelo y tests.** Navegación, selección, favoritos, cola de papelera, deshacer,
      geometría del recorte. Hecha cuando los 33 tests de `WINDOWS.md` sección 7 están en verde.
- [ ] **Fase 2. Ventana principal.** Sidebar (Favoritos y Ubicaciones), contenido en las tres vistas y
      barra inferior. Hecha cuando se navegan carpetas y se cambian las vistas y opciones.
- [ ] **Fase 3. Selección y teclado.** Ctrl+clic, Shift, Ctrl+A, multiselección, marco de selección,
      foco entre paneles. Hecha cuando funciona toda la tabla de teclas de `WINDOWS.md` 3.5.
- [ ] **Fase 4. Visor a pantalla completa.** Imágenes, vídeo y audio, flechas, Espacio y Esc.
- [ ] **Fase 5. Papelera y deshacer.** Cola en segundo plano, Papelera de reciclaje, alternativas sin
      borrado definitivo. Hecha cuando se pueden borrar 20 fotos seguidas y deshacerlas, y en una unidad
      de red nada se borra para siempre.
- [ ] **Fase 6. Recorte.** Hecha cuando se recorta una foto girada de móvil, queda derecha y Ctrl+Z
      devuelve el original.
- [ ] **Fase 7. Menú contextual y arrastrar.** Recortar, "Abrir con", "Mostrar en el Explorador",
      arrastrar a Favoritos y fuera de la app.
- [ ] **Fase 8. Icono e instalador.** `GrosView.ico` desde `logo.jpeg` y `GrosView-Setup.exe` con
      Inno Setup. Hecha cuando instala, arranca desde el menú Inicio y se desinstala.
- [ ] **Fase 9. Repaso final.** Recorrer la sección 3 de `WINDOWS.md` punto por punto en la app instalada.
