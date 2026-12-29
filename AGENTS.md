# Fibo Workspace Rules

## Local Mac App Deployment
After making code changes to the Fibo app (and passing tests), **always rebuild and deploy the updated local Mac app** (`FiboMac.app`) so it can be tested immediately on this Mac.

macOS rejects launching `Debug-iphoneos/Fibo.app` directly (`incorrect executable format`), so wrap it into `FiboMac.app` before opening:

```bash
export PATH="/Applications/Xcode.app/Contents/Developer/usr/bin:$PATH" DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# Requires DEVELOPMENT_TEAM set in Config.local.xcconfig (git-ignored)
xcodebuild build -project Fibo.xcodeproj -scheme Fibo -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/mac \
  CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates
pkill -f "Wrapper/Fibo.app/Fibo" || true
sleep 1
rm -rf .build/mac/Build/Products/Debug-iphoneos/FiboMac.app
mkdir -p .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/Wrapper
cp -a .build/mac/Build/Products/Debug-iphoneos/Fibo.app .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/Wrapper/Fibo.app
ln -s Wrapper/Fibo.app .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/WrappedBundle
open .build/mac/Build/Products/Debug-iphoneos/FiboMac.app
```

Confirm the new `Wrapper/Fibo.app/Fibo` PID is running before reporting back.

## Multi-Provider Session Handoff
If `.agent/HANDOFF.md` exists locally (git-ignored), read it along with `git status` and `git diff` at the start of a session so work continues cleanly across providers (e.g., Gemini, GPT/Codex, local models) without silos. Always trust `git diff` and test outputs over older notes.

**Always rewrite `.agent/HANDOFF.md`** (concisely, under ~80 lines):
- After every major code change or bug-fix batch (once tests/build pass), and/or
- After every new build is pushed (e.g., TestFlight upload or release bump), and/or
- Whenever asked to hand off.

Include: active goal, key decisions/constraints, modified files / current `HEAD`, last verified build/test results (and running `FiboMac.app` PID), and the exact next step. Never store secrets, tokens, or personal credentials in it.
