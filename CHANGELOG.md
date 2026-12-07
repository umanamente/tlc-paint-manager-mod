# Changelog

## 0.4.0-dev.2 (local candidate)

Enabled recipe learning, can transfers, native paint controls and the account preset library on Update 7 (Steam build 27024100). Existing ship and character presets work across the update. Update 7 keeps its existing per-account settings file.

## 0.4.0-dev.1 (local candidate)

Added Caretaker Kit actions, keybindings and a shared settings form. On Update 7, PaintManager imports existing account preferences into a separate settings file and restores them after restarting the game.

## 0.3.0

### Features

* **i18n:** translate PaintManager into all 14 game interface languages ([c1b2681](https://github.com/umanamente/tlc-paint-manager-mod/commit/c1b268193e77aecaf3de488a91d00568141e6ef7))

## 0.2.1

### Bug Fixes

* **ui:** use an original paint can icon for Deposit all paints ([a36cb2d](https://github.com/umanamente/tlc-paint-manager-mod/commit/a36cb2d04a06475678f174ac2961d7e0bc785995))

## 0.2.0

First public release snapshot.

- Browse learned and unlearned paint recipes and count physical paint in your backpack and player boxes around your ship. Learn an eligible recipe with four matching cans and keep the cans.
- Gather a chosen color to a backpack target, gather all colors that fit, and return identifiable borrowed paint to its original boxes. Configure the two deposit options independently.
- Save and preview named ship and character paint schemes. Applying a scheme uses real cans from the backpack and eligible boxes, and returns removed paint to the backpack.
- Follow the game language or select English or Russian in Settings. Ship radius, favorites, interface preferences and presets persist across sessions.
