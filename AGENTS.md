# Kagaz repository instructions

Read [HANDOFF.md](HANDOFF.md) before changing this repository.

## Android builds

Never build an APK locally, including debug, release, and ABI-split APKs. Run APK builds only through the [signed Android GitHub Actions workflow](.github/workflows/build-apk.yml), which runs on pushes to `main` and supports manual dispatch. For local Flutter verification, run `flutter test` from `apps/mobile`.

## Linux builds

Run Linux builds only through the [Linux GitHub Actions workflow](.github/workflows/build-linux.yml). Install the bundle produced by that workflow.

## Finish each change

1. Update [HANDOFF.md](HANDOFF.md) before committing. Record what changed, what was verified, and any work or verification that still needs attention.
2. Stage the files for the task, including the handoff. Preserve unrelated edits and untracked files.
3. Commit and push the changes to `origin/main`, then verify that the push succeeded. Follow any newer user instruction about the branch or whether to push.

Keep signing credentials, database tokens, and invitation codes outside the repository.
