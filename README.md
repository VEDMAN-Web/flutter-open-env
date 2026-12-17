# Flutter live view

See your Flutter app running while Claude builds it. No APK to download, transfer or install.

## 1. Phone inside the chat

Nothing to set up. Tell Claude: **"Use flutter-open-env and show me my app live."**

Your app opens in a phone frame beside the chat. You can tap, scroll and type in it. It updates after each change, usually in under a minute.

It cannot show camera, notifications, Bluetooth, ads or data from your server. Use the real phone for those.

## 2. Your real phone, with the USB cable

**One time only**

1. Install [Flutter](https://docs.flutter.dev/get-started/install/windows/mobile) and Android Studio on the computer.
2. On the phone: Settings > About phone > tap **Build number** 7 times.
3. Settings > Developer options > turn on **USB debugging**.
   Xiaomi, Redmi, Poco, Oppo, Vivo and Realme: also turn on **USB debugging (Security settings)** or **Disable permission monitoring**. Without it you can see the screen but not click it.

**Every time**

1. Connect the phone with the cable.
2. Drag your app's folder onto **start-live.bat**. Double-click it instead to try the demo app.
3. In the Claude desktop app, press **+**, then **Add folder**, and choose your app's folder.

The phone's screen opens at http://localhost:4321. Each change Claude makes shows up on the phone, and the app stays on the same screen. If a change has a mistake, the phone keeps the last working version.

## Good to know

- The first start takes a few minutes. After that, changes are quick.
- The phone screen page works only on your own computer. Nobody else can open it.
- Screen mirroring uses [scrcpy](https://github.com/Genymobile/scrcpy) (Apache 2.0).
