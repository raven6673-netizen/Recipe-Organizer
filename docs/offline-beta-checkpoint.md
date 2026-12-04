# Recipe Organizer: offline beta checkpoint

This is a test build, not a production update. Install the APK from the Android checkpoint artifact alongside your current app. It starts with its own empty pantry and cookbook. Keep your current app installed. No account, cloud setup, or real family data is needed.

Use the same preview install for every check. Note the phone model and Android version. For a failure, record the check number, expected versus actual, and an optional screenshot cropped to exclude personal details.

| Check | Try this | Pass if |
| --- | --- | --- |
| 1. Recipe imports | Import one PDF and one recipe card with a front and back. Compare each draft with the original before saving. Open the saved recipe, then tap Edit. | Name, ingredients, directions, and explicit times are legible and editable; the saved recipe opens as a card first. Report any missing text or time rather than guessing. |
| 2. Pantry label | Scan an everyday barcode and compare product, brand, and package size with the actual package. Try the separate label photos for a curved can. | You can review and correct the details before saving. A cropped or unreadable label doesn't silently become verified. |
| 3. Official source and allergen claims | Compare the gluten-free and regular Kikkoman hoisin bottles, if available. Review the exact official product page for each and try the package claim scan. | The manufacturer result is distinguished from the physical package. An explicit reviewed package claim is distinct from a warning or an unknown result. No indicator guarantees suitability; check the package. |
| 4. Plan, shop, and cook offline | Add a sample recipe with at least three steps, including “Stir for 10 seconds.” Turn on airplane mode, assign it in Planner, open Grocery checklist, tick an item, and copy the unchecked list into Notes. Open the recipe from Planner, advance to step 2, and back out to Home. Tap the recipe under Continue cooking. Try the timer, finish, then Mark cooked from the Planner slot. Close and reopen the app. | Checkmarks and cooked status survive reopening. The recipe resumes at step 2, finishing clears the saved spot, and the timer shows completion on screen only. Copying does not change the list or send anything. |

Manufacturer lookup and web imports need a connection; complete those before the offline test. If a test uses an official label, make sure it matches the actual package and size. An original PDF or label photo must not be committed to the public repository.

Suggested feedback: “1 pass; 2 fail: package size expected 12 oz (340 g), displayed ...; 3 not tested; 4 pass.”

Automated coverage does not replace camera, Android installation/update, or system clipboard testing on a phone. Backup/restore and signed in-place updates remain separate beta gates. The side-by-side preview deliberately cannot test upgrading the existing install.
