# RSS Scroller — Design Notes

## Visual theme
Fast, calm, high-density reading modeled on pre-redesign Feedly Classic. Chrome fades behind headlines and photography. Zero promotional banners, zero floating chat bubbles, zero purple AI sparkles.

## Color roles
One green accent across all themes; three crisp opaque reading canvases:

| Role | Light | Dark | OLED Black |
| --- | --- | --- | --- |
| Accent | `#2BB24C` | `#30C454` | `#30C454` |
| Background | `#FFFFFF` | `#16181A` | `#000000` |
| Drawer / Sidebar | `#F5F6F7` | `#101214` | `#050506` |
| Hairline | `#E6E8EB` | `#2B3036` | `#1F2327` |
| Title (Unread) | `#1A1D1F` | `#F1F3F5` | `#F4F6F8` |
| Title (Read) | `#8C959C` | `#6E767E` | `#626A71` |
| Snippet | `#566068` | `#A4AEB6` | `#9CA6AE` |

## Typography
- System SF Pro for maximum scan velocity in dense lists and Title-Only view.
- Reader typeface picker offers **San Francisco**, **New York**, **Georgia**, **Palatino** and **Avenir Next** with adjustable size (`13–24pt`) and line spacing (`Tight`, `Balanced`, `Relaxed`).
- Tabular digits (`.monospacedDigit()`) on every unread count, age timestamp, video duration, and page indicator.

## Apple HIG & Liquid Glass restraint
- **Liquid Glass is strictly for floating chrome** (reader action pills, iPhone Duo Cover quick-action rail, Triage dock, Undo toast, page pill, pull-up Mark All badge) via `GlassEffectContainer` / `.glassEffect(.regular.interactive())` on iOS 26+ with `.ultraThinMaterial` fallback on earlier OS versions.
- **Reading surfaces stay crisp and opaque** for maximum contrast and battery life.
- Every header button, floating control, and desk button enforces a **44×44pt minimum tap target**.

## Multi-device geometry
- **No hardcoded device-model branching for iPad vs Duo:** `DuoLayoutMetrics` classifies strictly from idiom, size classes, viewport aspect ratio, and live iOS 27.1 `UIHingeInteraction` status.
- **Physical hinge safety:** Unfolded Duo reserves a `24pt` vertical crease gutter dead-center between stream and reader; Tabletop reserves a `20pt` horizontal gutter between display and control deck. Zero text or buttons cross the crease.
- **iPad 11":** Portrait uses 2 columns (stream + reader) so neither column feels cramped; landscape uses 3 columns (sidebar + stream + reader).

## Quiet intelligence principles
- Invisible until useful.
- Every judgment (dedupe, triage rank, story update, alert hit) is explainable in **one line**.
- Every judgment is correctable with **one tap**, and corrections immediately retrain local/server state.
