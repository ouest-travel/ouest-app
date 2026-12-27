# Ouest

SwiftUI iOS app for collaborative group travel (Supabase backend, `supabase/`),
plus a small landing/link-preview site in `web/`. Architecture: `docs/ARCHITECTURE.md`.

## Design

- Read `DESIGN.md` before any UI work. It is the spec for tokens, components and motion.
- Building or restyling SwiftUI: use the `ios-design` skill.
- Reviewing or polishing an existing screen: use the `design-critique` skill.
- Building new UI: also consider the `deslop-ui` skill. It is guidance for new work, not a reason to rework existing screens unless asked. `DESIGN.md` wins where they conflict.
- New UI needs a pattern `DESIGN.md` doesn't cover: check the reference design systems in `docs/DESIGN_SKILLS.md`, Apple HIG first.
- External design skills we evaluated and how to install them: `docs/DESIGN_SKILLS.md`.

## Commands

- `/verify` runs build, tests and security checks. Run it before committing Swift changes.
- `/commit` commits and pushes.
