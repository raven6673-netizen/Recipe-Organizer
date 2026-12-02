# Testing and release gates

Development builds use synthetic recipes and inventory only. Never upload private household data to public CI.

## Virtual gates
- [ ] Android and Windows compilation and artifact generation
- [ ] Static analysis and unit/widget tests
- [ ] Responsive layout at phone, tablet and desktop sizes; light/dark themes
- [ ] Recipe CRUD, persistence, PDF sizes and original-source preservation
- [ ] Pantry quantities, unit conversions, expiration and confirmed deductions
- [ ] Household isolation, invitations, offline sync, conflicts and recovery
- [ ] AI provider mock tests, explicit paid fallback consent, uncertain OCR review
- [ ] Backup/restore, migration and signed-update verification

## Physical gates (after relevant virtual gates pass)
- [ ] Android install and launch, camera permissions and printed/handwritten capture
- [ ] Barcode/receipt scanning, microphone and voice commands
- [ ] Timers and notifications while backgrounded
- [ ] Airplane mode and reconnect
- [ ] Windows install, file import, PDF printing and update verification
- [ ] Two household devices edit concurrently; verify isolation and recovery

Record commit, build artifact, OS/device, steps, expected/actual results and pass/fail for every run. Debug builds are not production releases. Platform runners generated in CI are provisional; commit reviewed runners and pin SDK before release. Interactive emulators and physical devices have not been verified.
