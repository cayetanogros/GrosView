# SPEC — GrosView, "Vuelta del viaje"

GOAL:    the viewer understands, in 29 s, that GrosView turns a full trip folder ("400 fotos", the hook's figure) into the
         keepers (21) with five moves, and remembers "space, arrows, backspace, crop: all in one app".
OUTPUT:  HyperFrames, 1920 x 1080, 30 fps.
TIME:    29.0 s x 30 = 870 frames. Music bed `assets/music/bed.wav`, 127.9 bpm: beat 0.469 s
         (14.07 frames), bar 1.876 s (56.3 frames). Bar lines (s): 0, 1.885, 3.765, 5.645, 7.515,
         9.395, 11.265, 13.145, 15.025, 16.895, 18.765, 20.645, 22.525, 24.40, 26.27, 28.15.
         Every scene starts on a bar line.

LOOK:    Broadside bones in the app's colours (person's choice).
         Ground: vertical linear gradient, top #6FD0D2 -> bottom #237E85 (the logo's own gradient,
         bottom end deepened 8% so white text holds contrast), no texture, no grain, no vignette.
         Ink: #FFFFFF for every word; secondary lines #FFFFFF at 78%.
         Accent: deep ink teal #0B3A3E, rationed to the keycaps, the payoff number and the end card.
         Display: Barlow 900, lowercase, tracking -0.04em, 250 px (13cqw), line-height 0.88.
         Step titles: Barlow 900, lowercase, 112 px, tracking -0.03em, line-height 0.92, max 2 lines.
         Step numeral: Barlow 900, 300 px, #FFFFFF at 28%.
         Keycaps: IBM Plex Mono 500, 30 px, uppercase, tracking 0.14em, ink #0B3A3E on white,
         10 px radius, 14 x 26 px padding.
         Medium: the real GrosView UI, recorded from the demo build (`assets/footage/demo.mp4`,
         3024 x 1896, 60 fps). Shown on a "window card": 1140 x 715 px, radius 18 px,
         shadow 0 28px 70px rgba(6,40,44,0.35), 1px border rgba(255,255,255,0.18).
         Layout grid: 96 px outer margins; text column x 96-640; card x 700-1840, y 182-897.

OBJECTS: the GrosView window (sidebar, mosaic, bottom bar), the full-screen viewer, the crop frame,
         the app icon (`assets/brand/app-icon.png`, the real mark), the 40 -> 21 counter.

MOTION:  enter: power3.out 0.45 s; camera (card or footage push): power2.inOut 0.5 s;
         exit: power2.in 0.3 s. Type lands with a clip-path wipe upward (inset 100% -> 0) in
         0.35 s, never fade-and-slide. Secondary moves start 0.12 s after the hero, travel 60%.
         Footage pushes 1.6-2x into the control the step is about, then holds while the UI acts.

SHOTS:
  01 0.00-3.765  hook      "400 fotos del viaje" lands on beat 1; the mosaic card (40 photos)
                           rises under it; at 1.885 "¿con cuáles te quedas?". Hands off: the card
                           drops out as the type takes the whole frame.
  02 3.765-5.645 reveal    "grosview" display across the frame + "revisa y criba sin salir del
                           teclado". Hands off: the card returns from the right.
  03 5.645-9.395 paso 1    "1" + "tus carpetas, a un clic". Footage 0.9-4.9 s at 1.07x, pushed
                           1.9x into the sidebar: the star fills, the folder lands in Favoritos,
                           the mosaic opens.
  04 9.395-13.145 paso 2   "2" + "el mosaico, a tu medida". Footage 6.7-11.4 s at 1.25x: thumbnails
                           grow, tiles switch on.
  05 13.145-16.895 paso 3  "3" + "a pantalla completa" + keycaps ESPACIO  ← →. Footage 13.35-17.1 s
                           at 1x; the card grows to 1.35x while the viewer is open.
  06 16.895-20.645 paso 4  "4" + "criba sin miedo" + keycaps ⌫ ⌘Z. Footage 20.1-27.8 s at 2.05x:
                           three deletes, one undo, the rubber band, 17 photos gone.
  07 20.645-24.40 paso 5   "5" + "recorta aquí mismo" + keycap DOBLE CLIC. Footage 29.27-34.15 s at
                           1.3x: crop tool, frame drags in, applied.
  08 24.40-26.27 payoff    "400" counts down to "21" in #0B3A3E on white, + "fotos elegidas"; the
                           final mosaic (21 elementos) behind.
  09 26.27-29.00 end card  the app icon is carried in on beat, "grosview" wipes in beside it,
                           "Disponible para macOS" lands and holds 2 s; music fades out over 1.2 s.

SOUND:   bed at 0.9 volume from 0, fade-out 1.2 s at the end. Effects: one whoosh on 02->03 (the
         card's return), one pop on the payoff number, one impact on the mark landing. No clicks
         (no cursor on screen).

BANNED:  the defaults in `spec.md`, plus: a dark void ground; the logo docked in a corner;
         three-card rows; UI tilted in 3D; a small window floating in empty space;
         fade-and-slide-up titles; text moving after it lands; invented UI; the person's own photos
         or username anywhere.

QA:      frame 0 (thumbnail, never empty), 1.9 (tension line), 4.6 (reveal), 7.5 (star filled in
         the sidebar), 11.3 (tiles on), 15.0 (viewer), 19.0 (rubber band), 23.0 (crop applied),
         25.6 (21), 28.5 (end card held): each must read on a phone at a glance.
