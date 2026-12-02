---
name: Modira
description: Public site for Modira. A navy intake desk where monoline strokes travel and settle into the symbol's dome.
colors:
  navy: "#06214b"
  navy-2: "#0e3570"
  navy-line: "#1a4380"
  brand: "#0b45a0"
  brand-hover: "#093a88"
  brand-active: "#07306e"
  brand-soft: "#e6edfa"
  signal: "#2e7cf6"
  signal-glint: "#cfe0ff"
  connector-steel: "#7e95bb"
  canvas: "#f4f6fa"
  surface: "#ffffff"
  surface-2: "#f7f9fc"
  line: "#d6dee9"
  line-subtle: "#e6ebf2"
  ink: "#0e1b2e"
  ink-2: "#48596f"
  ink-3: "#5f7087"
  on-navy: "#ffffff"
  on-navy-2: "#c3cfe2"
  on-navy-3: "#a8bbd6"
  success: "#0d7355"
  success-bg: "#e3f3ee"
  warning: "#9e5605"
  warning-bg: "#fbefe0"
  error: "#b5342b"
  error-bg: "#fbeae8"
typography:
  display:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "clamp(2.25rem, 1.5rem + 3.1vw, 3.875rem)"
    fontWeight: 600
    lineHeight: 1.02
    letterSpacing: "-0.032em"
  headline:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "clamp(2rem, 1.45rem + 2.4vw, 3.25rem)"
    fontWeight: 600
    lineHeight: 1.06
    letterSpacing: "-0.028em"
  headline-section:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "clamp(1.625rem, 1.3rem + 1.3vw, 2.25rem)"
    fontWeight: 600
    lineHeight: 1.12
    letterSpacing: "-0.022em"
  title:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "1.25rem"
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: "-0.01em"
  lede:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "clamp(1.0625rem, 1rem + 0.3vw, 1.25rem)"
    fontWeight: 400
    lineHeight: 1.55
  body:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
    lineHeight: 1.6
  body-ui:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "0.9375rem"
    fontWeight: 400
    lineHeight: 1.5
  label:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "0.875rem"
    fontWeight: 600
    lineHeight: 1.375
  caption:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "0.8125rem"
    fontWeight: 400
    lineHeight: 1.375
  figure:
    fontFamily: "Archivo Variable, Helvetica Neue, Arial, sans-serif"
    fontSize: "3rem"
    fontWeight: 600
    lineHeight: 1
    letterSpacing: "-0.03em"
    fontFeature: "tnum"
  wordmark:
    fontFamily: "Modira Wordmark, Archivo Variable, sans-serif"
    fontWeight: 400
    lineHeight: 1
    letterSpacing: "0.01em"
rounded:
  sm: "4px"
  md: "6px"
  lg: "10px"
  xl: "12px"
spacing:
  "1": "4px"
  "2": "8px"
  "3": "12px"
  "4": "16px"
  "5": "20px"
  "6": "24px"
  "7": "28px"
  "10": "40px"
  "12": "48px"
  "14": "56px"
  "20": "80px"
  "28": "112px"
  gutter-sm: "16px"
  gutter-md: "24px"
  gutter-lg: "32px"
  shell-max: "1216px"
  section-y: "80px"
  section-y-md: "112px"
components:
  button-primary:
    backgroundColor: "{colors.brand}"
    textColor: "{colors.on-navy}"
    typography: "{typography.body-ui}"
    rounded: "{rounded.md}"
    padding: "0 20px"
    height: "44px"
  button-primary-hover:
    backgroundColor: "{colors.brand-hover}"
  button-primary-active:
    backgroundColor: "{colors.brand-active}"
  button-primary-lg:
    backgroundColor: "{colors.brand}"
    textColor: "{colors.on-navy}"
    rounded: "{rounded.md}"
    padding: "0 24px"
    height: "48px"
  button-secondary:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.md}"
    padding: "0 20px"
    height: "44px"
  button-secondary-hover:
    textColor: "{colors.brand}"
  button-light:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.navy}"
    rounded: "{rounded.md}"
    padding: "0 20px"
    height: "44px"
  button-light-hover:
    backgroundColor: "{colors.brand-soft}"
  button-ghost-light:
    textColor: "{colors.on-navy}"
    rounded: "{rounded.md}"
    padding: "0 20px"
    height: "44px"
  input:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body-ui}"
    rounded: "{rounded.md}"
    padding: "0 12px"
    height: "48px"
  input-compact:
    height: "44px"
  tag:
    backgroundColor: "{colors.brand-soft}"
    textColor: "{colors.brand}"
    rounded: "{rounded.sm}"
    padding: "2px 8px"
  flow-step:
    backgroundColor: "{colors.surface-2}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
  card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.lg}"
    padding: "24px"
  card-lead:
    backgroundColor: "{colors.navy}"
    textColor: "{colors.on-navy}"
    rounded: "{rounded.lg}"
    padding: "24px"
  intake-panel:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.xl}"
    padding: "28px"
---

# Design System: Modira

## Overview

**Creative North Star: "The Intake Desk at the Signal Box"**

Modira's public site is a working desk set inside a navy signal box. The first thing a visitor meets is not a brochure but the free-audit form itself, a white panel standing on a deep navy field. Around it, thin blue strokes travel in from the edges, bend, and come to rest on a solid dome: the symbol's own gesture (a monoline that flows down into a filled base) played at page scale. When the audit is sent, the strokes redraw and the dome fills. Flow becomes a solid foundation. That is the one signature moment, and the rest of the system stays quiet so it can land.

The world alternates two climates. Navy bands (`navy`) own the first viewport, interior page heroes, the dark feature sections and the closing conversion band; on them, text steps down through three on-navy tones and the only bright colour is the `signal` stroke. Light sections sit on a cool `canvas` with white surfaces drawn by a single pale hairline (`line-subtle`), never lifted by shadow. Density is moderate and editorial: generous section rhythm (80px, 112px from md), a 1216px shell, left-aligned headings, lists that read as ruled ledgers rather than grids of cards.

The voice of the visuals is signage, not marketing: Archivo at 400 and 600 only, tight negative tracking on display sizes, rectangular 4px tags, Lucide icons at a 1.75 stroke, and figures set large and tabular where money is shown. Nothing glows at rest, nothing bounces, nothing is decorated for its own sake.

**Key Characteristics:**
- Navy field plus light canvas: two climates, never a gradient between them.
- One bright colour (`signal`) used only as stroke, marker, focus and icon, never as text.
- Monoline strokes that draw, travel and settle into a dome; the dome is the system's only filled flourish.
- Flat surfaces with hairline borders; elevation appears only on floating overlays.
- Contained radii (4 to 12px) that echo the symbol's controlled curve.
- One lead item per group: a navy tile or a navy plan card among white siblings.

## Colors

A cool, navy-anchored signage palette: deep navy and a single committed royal blue, one electric accent reserved for strokes, and neutrals tinted 213 to 220 degrees so even the greys read as part of the blue.

### Primary
- **Royal Signage Blue** (`brand`): the one affirmative action colour. Primary buttons, inline links, the active step of the method, check icons on light ground, text selection. Hover deepens to `brand-hover`, press to `brand-active`.
- **Pale Signage Wash** (`brand-soft`): tag and chip background on light surfaces (the plan "Alcance" tag), hover fill of the light button on navy.

### Secondary
- **Deep Harbour Navy** (`navy`): the field. Home hero, interior page heroes, dark feature bands, the lead service tile, the lead plan card, the footer, the mobile menu sheet, the closing CTA band.
- **Raised Navy** (`navy-2`): the dome fill at rest, the static hero domes, the integration hub, tags on the navy lead card. It is the step that lets shapes sit inside the navy without a border.
- **Navy Rule** (`navy-line`): every hairline on navy (header border when scrolled, ledger rules, FAQ rules on navy, node borders, footer icon buttons).

### Tertiary
- **Electric Signal** (`signal`): strokes of the flow field and hero lines, the travelling dot in flow chains, the active nav underline, guarantee check boxes on navy, check icons on the navy plan card, focus outlines and input focus rings. It never sets text.
- **Signal Glint** (`signal-glint`): the bright head of the light pulse that runs along flow strokes and integration beams. Motion only.
- **Connector Steel** (`connector-steel`): the resting connector lines of the integration diagram, under the animated beams.

### Neutral
- **Cool Canvas** (`canvas`): page background and light section ground; also the hover fill for menu rows and light ghost buttons.
- **Paper White** (`surface`): cards, the intake panel, tables, inputs, the cookie bar.
- **Mist** (`surface-2`): table header rows and flow-step chips on light ground.
- **Field Rule** (`line`): input borders, ledger and FAQ rules, secondary button border.
- **Hairline** (`line-subtle`): card borders, table row dividers, dropdown and modal borders. Decorative only; never the sole boundary of a control.
- **Ink** (`ink`), **Slate Ink** (`ink-2`), **Muted Ink** (`ink-3`): headings, body copy, captions and helper text, in that order of emphasis.
- **On-Navy White, Frost, Haze** (`on-navy`, `on-navy-2`, `on-navy-3`): heading, body and tertiary text on navy. The secondary line of the home H1 is set in Haze.

### Feedback
- **Success / Warning / Error** (`success`, `warning`, `error`) with their `-bg` washes: included marks in the plan matrix (success), field and server errors in the audit form (error, always with an AlertCircle icon and text).

### Named Rules
**The Signal Is Never Text Rule.** `signal` (#2e7cf6) draws lines, marks, focus and icons. Any word that needs to be blue is `brand`.

**The Two Climates Rule.** A section is either navy or light. There are no gradients between the two and no mid-tone bands; the shift itself is the rhythm.

**The One Lead Rule.** In any group of peers, exactly one item may take the navy treatment (the lead service tile, the Growth plan). The others stay white on hairline.

## Typography

**Display Font:** Archivo Variable (with Helvetica Neue, Arial, sans-serif)
**Body Font:** Archivo Variable (same family)
**Wordmark Font:** Highway Gothic Plus 30 ("Modira Wordmark"), only inside the MODIRA lockup

**Character:** One grotesk at two weights does all the work. Display sizes tighten hard (-0.022 to -0.032em) so headlines read like road signage set close; body stays open at 1.6 leading.

### Hierarchy
- **Display** (600, clamp 36 to 62px, 1.02, -0.032em): the home H1 only. Its second sentence drops to Haze on a new line.
- **Headline** (600, clamp 32 to 52px, 1.06, -0.028em): interior page H1s in the page hero and the closing CTA band title.
- **Section Headline** (600, clamp 26 to 36px, 1.12, -0.022em): every section H2 via the section head, and the lead service tile title.
- **Title** (600, 20 to 24px, -0.01 to -0.015em): card and plan names, pain-list lines, the intake panel heading, legal H2s at 20px.
- **Lede** (400, clamp 17 to 20px, 1.55): the paragraph under a page or section headline, capped at 52 to 65ch.
- **Body** (400, 16px, 1.6): running text; FAQ answers and lists at 15px (`body-ui`). Legal prose at 1.75 leading.
- **Label** (600, 14px): form labels, flow-chain captions, flow steps.
- **Caption** (400, 13px): field hints, error lines, the data-protection summary.
- **Figure** (600, 48px, -0.03em, tabular): plan prices; table prices use `tnum` at body size.

### Named Rules
**The Two Weights Rule.** Archivo appears at 400 and 600 only. Emphasis comes from size and colour step, not from 700 or 800.

**The Wordmark Stays Home Rule.** Highway Gothic Plus 30 exists only in the MODIRA lockup. It never sets a heading, a number or a label.

**The No Kicker Rule.** Headlines stand alone. There is no uppercase tracked eyebrow above a section title; the section head is a headline and an optional lede.

## Layout

A single content shell (max 1216px) carries every section from header to footer, with a responsive gutter of 16px, 24px from 640px and 32px from 1024px. Sections breathe on a fixed vertical rhythm: 80px top and bottom, 112px from md; heroes run slightly tighter at the top (32 to 64px) so the form reaches the first viewport.

The grid is asymmetric two-column at lg: the home hero splits 1.1 to 0.9 (copy left, intake panel right), section heads split headline and lede, problem sections pair a section head with a ruled list (0.9 to 1.1). The services block is a 12-column bento where the navy lead tile spans 7 columns and two rows and the siblings take 5. Below lg everything collapses to one column in reading order, and on the home the form follows the headline while still inside the navy field.

Spacing comes from a 4px scale. Gaps in use: 8px between controls and chips, 12 to 16px inside forms and card grids, 20px between ledger rows, 40 to 56px between section head and content, 80px between paired columns at lg. Labels sit 4px from their control. Form rows align to the top so a field with a hint never stretches its neighbour.

Breakpoints are Tailwind's defaults: 640, 768, 1024px. The method timeline is horizontal from 768px and vertical below; the plan cards go three-up from 1024px; the plan matrix scrolls sideways inside its own frame below 768px with a white edge fade as the cue. `scroll-padding-top: 88px` keeps focused elements clear of the 72px sticky header.

## Elevation & Depth

The system is flat. Depth comes from the two climates (navy against canvas), from tonal steps inside navy (`navy-2` shapes on `navy`), and from hairline borders on white. No card, panel, tile or button carries a shadow at rest, and nothing lifts on hover; hover changes a border or a colour.

Shadows exist only for surfaces that genuinely float above the page: the services dropdown and the cookie preferences dialog. The sticky header gains a hairline and a 95% translucent fill with backdrop blur once the page scrolls.

### Shadow Vocabulary
- **Dropdown float** (`box-shadow: 0 18px 40px -16px rgb(6 33 75 / 0.35)`): the services mega-menu under the header.
- **Dialog float** (`box-shadow: 0 24px 60px -20px rgb(6 33 75 / 0.5)`): the cookie preferences modal, over a navy scrim at 45%.

### Named Rules
**The Flat At Rest Rule.** If it is part of the page, it has no shadow. Only an overlay that covers the page may cast one, and its shadow is tinted navy, never neutral grey.

## Shapes

Corners are contained, echoing the symbol's single controlled curve: 4px for tags, flow steps, check boxes and small links; 6px for buttons, inputs and menu rows; 10px for cards, flow chains, the plan matrix, the dropdown and dialogs; 12px for the large blocks (the intake panel, bento tiles, contact cards). Nothing is pill-shaped and nothing is a circle.

The recurring silhouette is the dome: a half-ellipse taller than it is wide (for example 150 by 170 or 190 by 210 radii) seated on the bottom edge of a navy band, filled `navy-2`, sometimes with a fainter inner arc. It appears in the home flow field, the interior page heroes, the lead service tile and the CTA band, and in miniature (24px) as the marker of the method's final step. Lines are 1 to 1.25px monoline strokes, square-ended at rest and round-capped for the travelling pulse.

## Components

### Buttons
Firm, rectangular, unadorned. The arrow is the only flourish.
- **Shape:** gently squared corners (6px); 44px tall (md, 20px side padding, 15px text) or 48px (lg, 24px padding, 16px text); semibold.
- **Primary:** `brand` fill with white text; hover `brand-hover`, press `brand-active` plus a 1px downward nudge.
- **Light (on navy):** white fill with navy text; hover `brand-soft`. The primary action on any navy band.
- **Ghost Light (on navy):** transparent with a 30% white border; hover full white border and an 8% white wash. The secondary action on navy.
- **Secondary (on light):** white with a `line` border and ink text; hover turns border and text `brand`.
- **Link:** `brand` text, underline on hover.
- **Arrow:** a 16px Lucide arrow at 1.75 stroke that shifts 2px right on hover (200ms, ease-out-quart).
- **Focus:** 2px `signal` outline at 3px offset. **Loading:** keeps full strength, adds a spinner, swaps the label ("Enviando solicitud…") and sets `aria-busy`.

### Tags and Flow Steps
- **Tag:** rectangular (4px), 12px semibold, `brand-soft` with `brand` text on light, `navy-2` with Frost text on navy; outlined `navy-line` chips list tools on the lead tile.
- **Flow step:** 4px chip with a `line` border on `surface-2` (light) or `navy-line` on `navy`, joined by a 1px vertical connector along which a `signal` dot travels.

### Cards / Containers
- **Corner Style:** 10px for plan cards and flow chains, 12px for bento tiles and contact cards.
- **Background:** white on canvas, `canvas` on white sections; the lead variant is navy with on-navy text.
- **Shadow Strategy:** none (see Flat At Rest).
- **Border:** 1px `line-subtle`; interactive cards turn the border `brand` on hover.
- **Internal Padding:** 20px compact, 24 to 28px standard, 36px for the lead tile at sm.
- **Plan card:** name and scope tag on one line, price as a 48px tabular figure with "/mes · IVA incluido", a ruled list of inclusions with check icons, and the action pinned to the card's bottom edge so sibling cards end on one line.

### Inputs / Fields
- **Style:** white fill, 1px `line` border, 6px corners, 15px text, 44 to 48px tall; hover border steps darker.
- **Focus:** border turns `brand` with a 3px `signal` ring at 25% opacity.
- **Error:** border `error`, a faint error ring, and a 13px error line with an AlertCircle icon under the field, linked by `aria-describedby`. A server error appears in an `error-bg` box that receives focus.
- **Checkbox:** 20px native checkbox tinted `brand`, label in Slate Ink at 14px.

### Navigation
- **Header:** sticky, 72px, wordmark lockup left (28px symbol), nav centre, client access link and the audit button right. On navy pages it is navy with Frost links; on light pages canvas with Slate Ink links. Hover lifts text to white or ink; the active item gets a 1px `signal` underline.
- **Services menu:** a two-column white dropdown (10px corners, hairline, Dropdown float shadow) of name plus one-line description.
- **Mobile:** a full-height navy sheet under the header with ruled rows of 18px semibold links and the two CTAs pinned to the bottom.
- **Footer:** navy, Frost text, 44px square social buttons outlined in `navy-line`.

### Flow Field (signature)
Three monoline `signal` strokes at 50% opacity enter from the edges of the hero shell, run above the headline and drop down the channel between copy and form onto a `navy-2` dome at the bottom edge, over a faint radial `signal` glow. Each stroke draws in (2.2s, ease-out-expo, staggered 0.1 to 0.5s), then a short `signal-glint` pulse runs along it on a 7 to 9s linear loop. The dome settles up from 86% height (900ms). On audit submit the field gains the settled state: strokes redraw at 90% opacity, the dome fills `brand` and its rim goes full `signal`, pulses speed to 2.2s, and navigation waits 1.4s for it. Mobile uses a shorter two-stroke version beside a small dome. Interior heroes and the CTA band carry still versions (three fading strokes and a dome) that draw once.

### Method Line
The method's five steps sit on one 1px `brand` line (horizontal from 768px, vertical below) that draws across on scroll (1400ms, ease-out-expo) and ends in a 24px dome marker that settles 1.1s later. Earlier steps carry numbered 4px boxes.

### Integration Diagram
Three source nodes and three destination nodes (navy chips, 6px corners) linked through a central hub by `connector-steel` curves, with animated `signal` to `signal-glint` beams loaded only when the diagram nears the viewport and frozen under reduced motion.

### Motion
Exponential ease-out (`cubic-bezier(0.16, 1, 0.3, 1)`) for every draw and settle, ease-out-quart (`cubic-bezier(0.25, 1, 0.5, 1)`) for hovers and the flow dot. UI transitions 150 to 300ms. Content never hides waiting for scroll: only the method line animates on scroll. Under `prefers-reduced-motion` every animation resolves instantly to its final state.

## Do's and Don'ts

### Do:
- **Do** open every navy band with the stroke-and-dome language, and keep the dome seated on the band's bottom edge.
- **Do** give each group of peers exactly one lead item in navy and keep the rest white on a `line-subtle` hairline.
- **Do** set blue words in `brand` (#0b45a0) and reserve `signal` (#2e7cf6) for strokes, marks, icons and focus.
- **Do** keep display type at least 2.5 times body size, at 600 weight with negative tracking.
- **Do** show money as large tabular figures with "IVA incluido" beside them.
- **Do** keep monoline strokes at 1 to 1.25px and Lucide icons at 1.75 stroke (2 to 2.25 only for check marks).
- **Do** resolve every animation to its final, fully visible state under reduced motion.

### Don't:
- **Don't** put a shadow on any card, tile, panel or button at rest, and don't lift elements on hover.
- **Don't** set any text in `signal`.
- **Don't** add uppercase, letter-spaced eyebrows or kickers above headlines.
- **Don't** use pill or fully round shapes, or radii above 12px.
- **Don't** use Highway Gothic Plus 30 outside the MODIRA lockup, or Archivo above weight 600.
- **Don't** hide content behind a uniform fade-in on scroll; only the method line draws on scroll.
- **Don't** add gradients between navy and light sections, or decorative gradients on surfaces.
- **Don't** distort, rotate, recolour semantically or box the Modira symbol.
