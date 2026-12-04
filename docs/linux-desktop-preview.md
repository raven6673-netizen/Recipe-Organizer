# Recipe Organizer: Linux desktop preview

This is an x86-64 Linux desktop build, tested in a virtual Ubuntu 22.04 session. It is not an Android APK, a web app, or a system installer. A graphical Linux desktop and GTK 3 runtime libraries are needed. No root access or Flutter SDK is needed to launch an extracted bundle on a compatible computer.

1. Download the `recipe-organizer-linux-x64-preview` artifact from GitHub Actions and extract the ZIP.
2. Extract the enclosed `RecipeOrganizer-Linux-x64.tar.gz`.
3. Keep the entire `RecipeOrganizer-Linux-Preview` folder together and launch using `Start-Recipe-Organizer`. From a terminal inside the extracted folder, run `./Start-Recipe-Organizer`.

Use the launcher rather than opening the bare binary: it puts data and settings for this preview in their own folders. The preview starts with a separate cookbook and pantry, and does not read data from another installation. Camera barcode and package-date scanning remain Android-only; you can enter pantry dates manually on Linux.

This bundle is built and tested on Ubuntu 22.04 x64, not on all distributions. If it does not open, run the launcher from a terminal and copy the error message. Do not remove existing installations or files.
