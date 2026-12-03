# Pantry barcode testing

In **Pantry → Find or add by barcode**, enter the digits manually on Android or Windows, or use the camera on Android. Android decodes UPC-A, EAN-8 and EAN-13 on device with the bundled decoder; GTIN-14 can also be entered manually. UPC-E camera scanning is not enabled.

Lookup uses local pantry entries only. Equivalent UPC-A/EAN-13 representations share a lookup key, but original digits are kept. No quantity changes until an item is saved. Different lots may share a barcode; choose the matching entry by name, location or date. For a new item, enter a name and quantity before saving. Local lookup never contacts an outside catalog.

Device check: upgrade in place, confirm previous stock remains, enable airplane mode, scan a grocery barcode and save a new item. Scan it again and verify it opens the saved entry without changing its quantity; then deny camera permission and verify typed digits still work. On Windows, repeat the lookup using typed digits.

## Optional online product lookup

An unknown barcode opens a manual draft. **Look up online** sends just that barcode for product lookup to [Open Food Facts](https://world.openfoodfacts.org/). No request is made on scan, for a local match, or when you skip the button. It does not send photos, item quantities, recipes, or pantry records. The provider receives standard connection information such as the device's public IP address and app user-agent.

Only blank name, brand, and package-size fields can be filled. Package size is independent of the amount on hand. Catalog data can be incomplete or inaccurate; check the package and edit the draft before saving. If the catalog and printed amounts disagree, enter the printed amount and units as shown. The app does not convert catalog sizes or replace saved corrections on a repeated scan. A missing product or network error does not disable manual entry. No product images or allergen/nutrition data are imported. Product names, brands and package sizes are sourced from Open Food Facts under the [Open Database License](https://world.openfoodfacts.org/terms-of-use).

Device test online with an unsaved grocery barcode: verify the app waits for the online button, suggests editable details, and only creates stock when **Save item** is pressed. Then scan again and verify the local entry opens without an online lookup. Repeat with networking disabled to check the manual fallback.

## Read the printed package (Android)

In a new or existing pantry item, tap **Scan package label** and photograph the front of the box. The app reads the temporary photo on-device and does not send it to the product catalog. Choose text for the product name and brand and verify the net weight. Where the package prints both metric and US amounts together, keep both as written. Only the fields you choose are added to the draft. **Save item** is still required.
