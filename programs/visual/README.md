# ai-wright visual stress tests

Eight pages of deliberate UI abuse:

1. **Text** — fixed-width labels, ellipsis, an intentionally unclipped label, long buttons,
   badges, wrapped paragraphs and a tight table.
2. **Bidi** — Arabic, Hebrew, mixed LTR/RTL, bracket pairs, an RTL field, Thai and Devanagari
   fallback. (Thai and Devanagari draw as boxes unless the machine has a font with those glyphs, as on a
   stock Windows install. LÖVE supplies fallback glyphs but no shaping.)
3. **Grid** — frozen columns, horizontal scrolling and a selected-row detail band.
4. **Controls** — narrow checkboxes, radio, switch, fields, multiline scroll, select, spinner,
   tabs and overflow buttons.
5. **Overlays** — open menubar, context menu and toast.
6. **Dock** — nested split panes with long titles and wrapped copy.
7. **Windows** — three overlapping floating windows with long titles and buttons.
8. **Dialog** — a modal wash, wrapped body, long button labels and a toast.

Outlined boxes are measurement aids. Text painted outside an outline is a bleed bug; an
outline with no ellipsis is intentional and marked "no ellipsis on purpose".

```sh
tools/run-program.sh programs/visual --page 1 --shot text.png
tools/visual.sh /tmp/ai-wright-visual
```

The second command captures all eight pages in every built-in theme (dark, light, midnight, ember, paper,
contrast). It needs a display;
the headless spec suite does not.
