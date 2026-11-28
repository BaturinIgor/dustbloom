# CloudKit (neighbours' islands)

Container: `iCloud.game.dustbloom.app`, public database only. Record types and indexes are in `schema.ckdb`.

One-time setup (on the Mac, Xcode signed in):
1. Build once with automatic signing: Xcode registers the container.
2. Import the schema to Development:
   `xcrun cktool import-schema --team-id <TEAM> --container-id iCloud.game.dustbloom.app --environment development --file client/cloudkit/schema.ckdb`
   (needs a management token: `xcrun cktool save-token --type management`, created in CloudKit Console → Settings → Tokens).
3. Before the App Store release: CloudKit Console → Deploy Schema Changes to Production.
