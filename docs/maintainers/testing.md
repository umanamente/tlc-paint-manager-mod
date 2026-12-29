# Testing

Run the [checkout checks](development.md#verify-a-checkout) for code and packaging changes. Python tests execute Lua against game-shaped fixtures, check persisted data and validate the release ZIP. Unreal widget lifetime, native transfer semantics and save restoration also need observations in a real game session.

## Title-menu account settings

On Update 7 (Steam build 27024100, UE4SS 527a483b, Kit 0.13.2), the title menu provided a primary LocalPlayer through `VoyageGameInstance:GetPrimaryPlayer()`. The game's `VoyageSaveGame:GetSaveGameUserId(LocalPlayer)` selected the expected Steam account while the gameplay restoration context was unavailable.

In an isolated profile, PaintManager 0.4.0-dev.4 published a seeded 45 m radius, accepted 40 m through its Kit settings handler and read 40 m on a cold start. In a second profile without a SaveGames directory, it published the 35 m default and saved 50 m. After creating the empty account directory and restarting, it recovered 50 m and accepted 45 m in the same early preferences file. All checks ran at the title without loading a world.

## Update 8 qualification

Tested a local 0.5.0-dev.1 package on Windows Steam build 27464364 (0.12.0.656598) with UE4SS 527a483b, Caretaker Kit 1.7.0 and SDK 1.4.0. The test installation used its own profile, copied account files and a copy of a manual save. A fresh JMAP captured after world load contained all 273 reflected methods in [the reference inventory](native-call-contracts.json). Parameter metadata and sizes matched.

| Operation | Observed in game |
| --- | --- |
| Learn | Bubble Octo unlocked with eight matching cans. Learn all unlocked the remaining 20 eligible recipes. The backpack and 81 in-range boxes retained their contents across both checks. |
| Four-can threshold | Three accessible Ink Strip cans produced no grant attempt. A fourth can yielded exactly one new Vault entry. All 974 occupied physical slots including serialized data, plus 133 resource readings across 109 modules, matched before and after learning. |
| Gather and return | Gathered five cans, returned one and then the remaining four. A separate 425-can gather and return restored each inventory's item totals with zero skipped cans. |
| Container and editor controls | The ship editor and character inventory received their preset controls. A live container button moved one can. Separate checks verified six cans through Deposit all paints and five additional cans through Deposit Similar. |
| Presets | Fin 1 changed the deck and Save test 13 changed five character zones. Inventory and equipment totals were conserved. A temporary preset was created and deleted. |
| Cold restart | After an ordinary save to a new slot, the game restarted with a clean ZIP. All 122 extracted files matched the package manifest. An independent observer found all 21 learned recipes, the expected paints in all nine zones and matching item totals for each of 82 inventories. |
| Unverified build | Only the isolated Steam manifest was changed to report build 99999999. The window displayed a Russian compatibility warning. Learning, gathering and applying a preset were rejected. Four existing presets were browsed, a fifth was created and deleted and a favorite was switched off without save staging. |
| Return to Update 8 | The title read the 45 m setting saved during limited mode. After restoration and reconciliation the favorite was still off. All 16 original profile files retained their initial SHA-256 values. |

The action checks used game-thread callbacks on a temporary instrumented installation, including real UMG widgets and native inventory operations. The cold restart used a separate observer with the unmodified packaged mod. Mouse hit testing and behavior on a future game binary remain unverified.

## Update 7 qualification

PaintManager 0.4.0-dev.2 was exercised on Steam build 27024100 with UE4SS 527a483b and Caretaker Kit 0.12.1. An isolated game installation loaded a copy of an existing manual save and its account library. The native signatures of all 248 engine and game methods in the reference inventory matched the running build.

| Operation | Observed in game |
| --- | --- |
| Learn | Bubble Octo became known with eight cans. All 618 occupied slots in the backpack and 82 nearby boxes kept their item identities and quantities. |
| Four-can threshold | Existing Ink Strip cans were moved to a box outside the ship radius. Three eligible cans produced zero grant attempts. Bringing a fourth can into the backpack unlocked the recipe. The only change to the native vault was one recipe entry. All 968 occupied physical slots, including their serialized data, and 132 resource readings on 109 ship modules were identical across the grant. |
| Learn all | All 20 remaining eligible recipes were learned. The backpack and 126 loaded boxes matched their pre-action contents. |
| Gather and return | Gathering four Bubble Octo cans changed the backpack from one to five and the original box from seven to three. Returning one can and then the remaining three restored all item totals per inventory. |
| Apply existing presets | Fin 1 changed the deck. Save test 13 changed all five character zones. All nine equipped zones matched the saved layouts. Total stock across inventory and equipment was conserved. |
| Restart | After an ordinary game save and a full process restart with the packaged ZIP, an independent observer read the recipe vault, the nine equipped zones and all nearby inventories. They matched the saved result. Hashes of all 13 original save and account files matched their initial values. |

The action checks called the same game-thread handlers as the window. The threshold and bulk checks also exercised the gameplay modules directly. The cold-restart observer ran separately from the byte-verified release package.

## Manual release smoke test

Use a backed-up test save and the candidate release ZIP. Record the mod version, game build, UE4SS revision, language and which steps actually ran.

| Check | Expected observation |
| --- | --- |
| Install and open | The ZIP installs under `ue4ss/Mods/PaintManager/` and UE4SS logs a successful startup. Near the ship, open with Ctrl+Alt+F10, close with Escape and reopen using the cockpit editor. Verify mouse and game input return on close. |
| Load and lose signal | Read the three paint tabs, move beyond the selected radius, then return and reopen. Confirm the disconnected view clears and loaded boxes are counted again. |
| Learn | With four matching cans, note backpack and box totals. Use **Learn** on one locked recipe. Check membership in the game's own interface and compare the same inventory totals afterward. |
| Gather and return | Top up a color from two identified boxes and return the borrowed cans. Check both quantities and original destinations. Try a full destination, then cancel a bulk operation between moves. |
| Deposit | With a box that already contains paint, try **Deposit similar** with its grouping option on and off. Enable **Show Deposit all paints button**, click the paint can and verify non-paint items remain in the backpack. |
| Presets and persistence | Save one ship scheme and one character scheme. Apply a changed layout with a free backpack slot. Inspect both the equipped and removed cans. Make an ordinary game save, restart and reload, then check the presets and settings again. |
| UI and localization | Check that each of the 14 language names is reachable in Settings. Try both Spanish variants and return to **Follow game language**. Select Japanese or Simplified Chinese while the game uses English and inspect glyphs in the mod window and its native editor controls. Check long labels and help at narrow and wide sizes. Reopen the window to verify the choice persists. |
| Window and controls | Leave the window open for several minutes, switch tabs and check input and textures. |
| Remove | Close the game and remove the mod via the installation method used. Confirm that the test save can be opened and the usual game controls work. |

For a native call change, compare the actual receiver, argument types, return and observed effects with the [call inventory](native-call-contracts.json). A fixture can model a return value even when the actual game binding differs. Include the observed result or the outstanding scenario in release notes.
