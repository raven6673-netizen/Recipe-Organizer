# Pantry barcode testing

In **Pantry → Find or add by barcode**, enter the digits manually on Android or Windows, or use the camera on Android. Android decodes UPC-A, EAN-8 and EAN-13 on device with the bundled decoder; GTIN-14 can also be entered manually. UPC-E camera scanning is not enabled.

Lookup uses local pantry entries only. Equivalent UPC-A/EAN-13 representations share a lookup key, but original digits are kept. No quantity changes until an item is saved. Different lots may share a barcode; choose the matching entry by name, location or date. For a new item, enter a name and quantity before saving. No outside product catalog, image uploads or network lookup is used.

Device check: upgrade in place, confirm previous stock remains, enable airplane mode, scan a grocery barcode and save a new item. Scan it again and verify it opens the saved entry without changing its quantity; then deny camera permission and verify typed digits still work. On Windows, repeat the lookup using typed digits.
