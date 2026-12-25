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
