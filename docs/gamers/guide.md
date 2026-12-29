# Using PaintManager

## Find a paint or learn a recipe

Open the window with **Ctrl+Alt+F10** while on foot, or choose **Open PaintManager** in the cockpit paint editor. Press **Escape** to close it. PaintManager reads the backpack and loaded Small, Medium and Large player storage boxes within range of the selected ship. The default radius is **35 m** and can be raised to **50 m** in **Settings**.

Open PaintManager through **F1**, **Mod Settings**, or its window shortcut. The Kit form and the mod window share the same preferences. Choose a language in either settings window. For the backpack target enter a whole number or `all`. Updates 7 and 8 save preferences in `PaintManager.settings.ini` beside the Steam account's library. If you first change preferences before the game creates that account directory, PaintManager uses `Saved/PaintManager.<SteamID>.settings.ini` and continues using it after your first world save. On first use, it reads the settings from the existing local library or its backup. This also works when the Kit host is absent. The original supported build continues to use its account library and save mirror. Developer shortcuts appear in Keybindings and require developer tools to be enabled.

Use **Learned** for recipes your character already knows, **Can Learn** for recipes ready to learn and **Need Cans** to see which unlearned colors need more stock. Search by the name shown in the game. A learned recipe can have zero cans.

Learning requires four matching physical cans across eligible storage and the backpack. Wait for the stock count to finish, select the color and click **Learn**. The mod checks your current stock and preserves the cans. **Learn all** processes all eligible colors, including results hidden by the current search. Opening the window alone only reads the collection.

## Gather, return and deposit cans

- **Top up** brings the selected color from ship boxes into your backpack. The target counts cans you already carry. With a target of five and two in your backpack, the mod looks for up to three more. In **Settings**, choose one, five, a custom number or all available cans of that color.
- **Move all paints to backpack** handles every color, including duplicates, until a slot or weight limit prevents further transfers.
- **Return to original box** sends a borrowed can back. **Return all paints to boxes** also works on the **Signal lost** screen. Each original box must still be loaded and accessible with room for the return. Moving or mixing stacks yourself can make their origins impossible to verify. The result reports confirmed moves and skips.
- In an open player box that already contains paint, **Group all colors in Deposit similar** lets the game's deposit action accept every paint color from your backpack. The setting defaults on. **Show Deposit all paints button** is a separate option, off by default. Enable it to show a paint can beside **Deposit all paints** when both inventories contain paint.

## Save and apply a paint scheme

1. Open **Presets** and choose **Ship** or **Character**. Save the current configuration and give it a name. The native ship paint editor and character paint bar also have a **Save Preset** button.
2. Select a saved row to see the paint for each zone. **Current** identifies a layout matching the selected target.
3. Before clicking **Apply**, leave backpack space for removed cans. PaintManager uses backpack paint first and looks for missing colors in eligible ship boxes. A color swap returns the old can to your backpack before equipping the replacement. If the replacement cannot be completed, read the result and inspect the zone and backpack.

Your account library stores presets and favorites locally. On a supported build, an ordinary game save also keeps a copy of the staged library. Use the game's usual save action to keep the session's gameplay changes.

## After a game update

If PaintManager cannot identify the Steam build or has yet to verify it, the window shows a compatibility warning. When PaintManager can confirm your account, it can save settings locally. In a loaded world with a readable account library you can browse paint, change favorites and manage local presets. These changes stay on this computer until a supported build can sync the library again.

While the warning is shown on an unknown build, learning recipes, moving cans through PaintManager and applying presets are disabled. Extra buttons in the game's editors and containers are hidden. PaintManager leaves the copy inside the game save alone.

## Caretaker Kit settings

If Caretaker Kit is missing, select the mod name below **Install CaretakerKit** to see which mods use Kit. Select **×** to shrink the button or **«** to restore it. The game remembers your choice across restarts.

If account settings are waiting for a response, **Stop waiting** pauses account lookups and preference reads until you choose **Retry**. You can close Mod Settings and return to the paused group during the same game session.

On Update 7 or 8, open **Mod Settings → PaintManager** in the title menu to edit the active Steam account’s preferences before loading a save. The in-game window uses the same values. Opening the paint collection and working with ship storage require a loaded game. The language buttons preview the translated controls. **OK** applies the edits and **Revert** clears them. The ship radius slider offers **35, 40, 45 and 50 m**. An older saved radius stays in effect until you choose a new one. Hover over the information icon for details or the reset arrow to see the default. To see the developer settings, enable the global **Debug** filter.

From the pause menu, **Open PaintManager** continues the game and then opens the paint window. If you have edited settings, you can apply or discard them before opening the window.

## Language

PaintManager starts with **Follow game language**. To use a different language for the mod, open **Settings → PaintManager language** and select the language by its own name. The choice is saved with your preferences. Choose **Follow game language** to switch back. Paint names follow the game's language, and your saved paint schemes keep the names you gave them.

PaintManager supports all 12 interface languages listed on Steam. These are English, French, German, Italian, Japanese, Polish, Brazilian Portuguese, Russian, Simplified Chinese, Spanish (Spain), Spanish (Latin America) and Ukrainian. Both Spanish translations have their own buttons, **Español (España)** and **Español (Latinoamérica)**. [The Last Caretaker on Steam](https://store.steampowered.com/app/1783560/The_Last_Caretaker/?l=english)

PaintManager also offers Finnish (**Suomi**) and Swedish as used in Finland (**Svenska (Finland)**). The reference game build includes localization resources for both. If the game language has no matching translation, PaintManager uses English. Developer tools and diagnostic output can appear in English.

[Troubleshooting](troubleshooting.md)
