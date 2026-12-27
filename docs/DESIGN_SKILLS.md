# Design skills: research notes

Sourced from [designeer.xyz](https://designeer.xyz/), a curated directory of
interface craft, component libraries, AI tools and design engineers, plus the
collections it points to. Researched October 2026.

## What we adopted (in this repo)

| Item | Where | Why |
|---|---|---|
| `DESIGN.md` | repo root | The DESIGN.md convention (Google Labs, popularised by Refero Styles, designmd.me and typeui.sh on designeer's Build page) gives agents exact visual constraints. Ours is generated from `Theme.swift` and the colorsets. |
| `ios-design` skill | `.claude/skills/ios-design/` | HIG non-negotiables and SwiftUI craft, wired to `OuestTheme` tokens. Inspired by `ebuntario/apple-hig`, `wshobson/mobile-ios-design` and petekp's SwiftUI playbook. |
| `design-critique` skill | `.claude/skills/design-critique/` | Structured 9-lens critique with prioritised fixes, modelled on the `visual-critique` plugin in `Owl-Listener/designer-skills`. |
| `deslop-ui` skill | `.claude/skills/deslop-ui/` | Rules for removing generic AI-looking UI: less text, fewer borders and badges, clearer layout. Unmodified copy of [gwevans/skills](https://github.com/gwevans/skills) at commit `bccaa78` (added December 2026). |

`deslop-ui` is written for web apps, and it defers to project rules where they
conflict. In the iOS app, `DESIGN.md` wins. In particular:

- Destination gradients, `MeshGradientHeader` and the medal effects are part of
  the brand, so its "no glows, gradients" rule doesn't remove them.
- Its rules on URLs for tabs, HTML inputs, tooltips, scrollbars and the
  14-inch-laptop fold apply to `web/` only.

To update it, copy the newer `skills/deslop-ui/SKILL.md` over ours and change
the commit above.

## Reference design systems (new work)

When new UI needs a pattern that `DESIGN.md` doesn't cover, check how an
established design system handles it instead of guessing. List suggested by
[@maxinspo](https://x.com/maxinspo/status/2136754550472056863), December 2026.

| System | Look here for |
|---|---|
| [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/) | Start here for the iOS app: layout, typography, navigation, accessibility |
| [Google Material 3](https://m3.material.io/) | Responsive and adaptive layouts, component states |
| [Atlassian](https://atlassian.design/) | Spacing rhythm, collaboration patterns, UI copy |
| [Microsoft Fluent 2](https://fluent2.microsoft.design/) | Spacing and how design tokens are structured |
| [IBM Carbon](https://www.carbondesignsystem.com/) | Grids, spacing tokens, data-heavy screens, charts |
| [Ant Design](https://ant.design/) | Forms, tables and dashboard grids (`web/` only) |

- Borrow the reasoning, not the look. Translate it into `OuestTheme` tokens
  and native SwiftUI components.
- Keep our 4pt spacing scale and type scale. Don't mix in another system's.
- Where they disagree: `DESIGN.md`, then Apple HIG, then the others.
- If a borrowed pattern adds a token or component, add it to `DESIGN.md`.
- This is for new work. It isn't a reason to rework existing screens.

## Worth installing locally (optional)

These are plugins rather than repo files, so each developer installs them in their own Claude Code:

```
/plugin marketplace add Owl-Listener/designer-skills
/plugin install visual-critique@designer-skills      # /critique-screen, /critique-ux
/plugin install interaction-design@designer-skills   # states, onboarding, errors, forms
/plugin install ui-design@designer-skills            # /platform-audit (iOS), /color-palette, /type-system
/plugin install design-research@designer-skills      # personas, interviews, usability tests
```

- **[Owl-Listener/designer-skills](https://github.com/Owl-Listener/designer-skills)**
  (MC Dean, MIT): 33 plugins, 273 skills, 76 commands across research, UX
  strategy, UI, interaction, design systems, prototyping, ops, AI product
  design and inclusive design.
- **[ebuntario/apple-hig](https://github.com/ebuntario/apple-hig)** (MIT): the
  full HIG as 68 reference files and checklists. Use it when `ios-design` isn't
  deep enough on a specific component or technology (widgets, Live Activities,
  Dynamic Island).
- **Refero MCP**: real product screens and flows an agent can search for reference before designing.

## For `web/` only

- `npx typeui.sh pull <style>` pulls style skills from
  [bergside/awesome-design-skills](https://github.com/bergside/awesome-design-skills) (67 styles).
- shadcn/ui skills and registries (designeer Build → Skills) only apply if the web app moves to React components.

## Evaluated and skipped

Most of designeer's Components and Visuals sections (React/Tailwind component
libraries, shaders, 3D) don't apply to a SwiftUI app.
