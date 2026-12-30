# Backlog

## Built, not shipped

- **My Pins** and the **first-run tutorial**.

## Later

- **Group trip chat.** Members of a trip can message each other, drop a pin or location
  into the chat, and add it to the itinerary from there. This is how pins get shared.
- **Explore as a feed you can post to.** People type posts, not only browse shared trips.
  User posts need report and block on every one (App Store rule); start from
  `ModerationService`. Invite links must never appear in public posts.
- **Entry requirements without internet (premium).** The checklist and visa answers for a
  trip still open on landing or at check-in with no connection.
- Profile default currency for totals when a trip has no budget.
- Live updates for the packing list.
- Instagram Story sticker: needs a Meta app ID in both xcconfigs (`META_APP_ID`).
- Test Delete Account on the live app.
- Check the App Store privacy label, including sharing.
- Unsplash production access.
- App Store link on the landing page.
- Packing header text flicker and compiler warnings.
- Suitcase polish; delete leftover worktrees.
- `project.yml` is out of date. Do not run `xcodegen generate`: it drops
  entitlements and Info.plist keys and adds a service role key entry.
