# REVIEW — GrosView, "Vuelta del viaje" (29 s, 1920x1080, 30 fps)

## Creative calls
- Storyline A, "Vuelta del viaje", picked by the person. Not built: B "Solo teclado" (giant keycaps cut on
  the beat) and C "Una foto, de principio a fin" (one continuous take ending in a match cut to the logo).
- Broadside bones (massive Barlow 900, flat type, one ink) in the app's colours: teal gradient
  #55BEC1 -> #1F737A (the logo's gradient, deepened for white-text contrast), white type, deep teal
  #0B3A3E for step numbers, keycaps and the payoff chip.
- Sentence case everywhere (person's rule); the brand is "GrosView".
- "400 fotos" in the hook and payoff is the person's figure; the recorded demo folder holds 40 photos
  and ends with 21. The app's own counter in the footage (bottom bar) is too small to read at this size.
- Real UI only: every app frame is the GrosView demo build recording itself (`mac/build-demo.sh`), with CC0
  sample photos (Openverse: StockSnap, Wikimedia Commons) in `/Users/Shared`; no personal photos, no
  username on screen. No cursor (the person approved a cursorless recording).

## Measured
- `hyperframes check`: no errors, no warnings. Info kept on purpose: the hook card bleeds 60 px off the
  right edge (Broadside crowding); paso-1's footage overflows its card while pushed in (clipped by the card).
- Review sheets (beats, seams, phone width) read: every line holds long enough, titles stay inside safe
  areas, the cut into each scene has no jump.
- Sound: bed + whoosh (card entry), pop (21 lands), impact (riser into the mark). Placement and levels
  measured from the files; nobody has listened to the mix.

## Weakest shot
- Paso 2 ("El mosaico, a tu medida"): the thumbnails growing is real but reads small inside the card.
  With more time: push the camera into the bottom bar's slider as it moves, then pull back to the grid.

## Footage notes
- ScreenCaptureKit writes frames only when the screen changes, so the demo's marks drift after long
  holds; scene in-points were set from the picture (scene detection + frames), not from the marks.
