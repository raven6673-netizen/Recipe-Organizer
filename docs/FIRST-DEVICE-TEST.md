# First device test: offline cookbook and PDF import

Use the **0.1.0-dev.6+8 debug packages** from [Virtual development builds #64](https://github.com/raven6673-netizen/Recipe-Organizer/actions/runs/46998952190#artifacts), app commit `da864a3`. The builds passed Flutter analysis and tests. [Virtual launch checks #5](https://github.com/raven6673-netizen/Recipe-Organizer/actions/runs/47002977212) passed on those same packages: Android installed and opened in an Android 15 emulator, and the Windows bundle opened a window on the hosted runner. A hosted launch does not verify camera capture, offline OCR, local file dialogs, or printing on real hardware.

Use a test device or profile and synthetic recipes only. Do not uninstall an existing copy that contains data you need: an uninstall can remove the local cookbook. These are development packages, not production installers.

## Android: camera, PDF recognition, and persistence

- [ ] Unzip `android-development-apk`, install `app-debug.apk`, and open the cookbook. Prepare a printed sheet and a two-page scanned PDF of the synthetic recipe below, and save the PDF locally. Turn on Airplane mode and confirm Wi-Fi stays off.
- [ ] Open **New recipe → Photograph original recipe**. Cancel once, then capture the printed sheet. Confirm the capture opens and the **Original recipe scan** is visible. If Android prompts for permission, record what happens when you deny it and retry.
- [ ] Tap **Recognize printed text**. Cancel the first review and confirm the editor has not changed. Run it again, choose **Use text in editor**, then **Extract ingredients and instructions**. Compare both quantities and step order with the paper before choosing **Apply draft** and **Save recipe**.
- [ ] In a separate **New recipe** with no source text, choose **Attach original PDF**, then **Recognize PDF text**. Verify text from both pages reaches the review and that cancelling does not apply it. Accept, save, and use **View original PDF** and **Export original PDF** to verify the original still has both pages.
- [ ] Close and reopen the app offline. Check that both recipes and their attachments persist. Delete and restore one synthetic recipe; reopen the scan or PDF after restoration.

## Windows: file picker, PDF export, and print

- [ ] Unzip the entire `windows-development-bundle` into one folder. Run `recipe_organizer.exe` there; keep the adjoining DLLs and data folder in place.
- [ ] Open **New recipe → Import text file** with the synthetic recipe saved as a UTF-8 text file. Review and save. On a second recipe, attach the scanned PDF, preview it, and export it. Windows does not run automatic PDF recognition in this build.
- [ ] From a saved recipe, open **Scale recipe → PDF recipe card**. Preview a 4 × 6 card, then try printing through your default printer or Microsoft Print to PDF. Open the result and verify the recipe text and page size. Close and reopen the cookbook to confirm the saved recipe is still there.

## Synthetic fixture

Copy this into a UTF-8 text file and print it for the camera test. For the two-page PDF, put the title and ingredients on page 1 and the instructions on page 2, then scan or save the pages as images in one PDF.

```text
Scout Test Oats

Ingredients
1 cup oats
2 cups water

Instructions
Combine oats and water.
Simmer for 5 minutes.
Stir and serve.
```

Report the device and OS, the first failing checkbox, the exact error or result, and whether the device was offline. A pass for the first hardware milestone requires Android capture and both OCR reviews, attachment persistence, and Windows import/preview/export/print to work on their respective devices. Website import, household sync, and production signing are outside this test pass.
