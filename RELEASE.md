# Releasing and recovering

The owner of the repository is responsible for each step.

## Release

1. `main` is green in GitHub Actions.
2. Run the whole test suite in Xcode (⌘U), then the unit tests once more in German (Edit Scheme > Test > App Language).
3. Raise the build number (`CURRENT_PROJECT_VERSION`). Raise the version (`MARKETING_VERSION`) for a new release.
4. Product > Archive. Upload to TestFlight and use the build on a real iPhone, updating over the previous version so your data is migrated.
5. Tag that commit and push the tag: `git tag v1.0-1 && git push origin v1.0-1`.
6. Submit. For updates, turn on **phased release**.

## When something is wrong

- **Stop the spread:** pause the phased release in App Store Connect (up to 30 days; people can still update by hand).
- **Fix forward.** A tag only marks what shipped. An older build can't open data saved by a newer database version, so never ship old code after a database change. Fix, raise the build number, submit again, and ask for an expedited review if people can't use the app.
- **Someone's data won't open:** tell them not to delete the app. The file is left untouched. If the phone is almost full, freeing space and reopening helps. If a bug in the app is the cause, a fixed update opens the data. Pantry Ping offers Start Fresh only when it has confirmed that the file is damaged; an update can't repair that file, and Start Fresh keeps it as a backup.
- **After Start Fresh:** the old database is kept beside the new one as a backup; deleting the app deletes it. There is no in-app restore. If Start Fresh was interrupted, part of the old data may be in that backup.
- **A database change** needs a new schema version, a migration, and a test that opens a database saved by the previous version.
