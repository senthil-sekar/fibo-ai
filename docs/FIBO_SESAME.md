# Fibo’s first body · Sesame

Start with [Dorian Todd’s Sesame](https://github.com/dorianborian/sesame-robot) and its stock ESP32 firmware. Fibo handles speech input, recognizes explicit commands and asks for a tap. Sesame handles servo timing and the OLED. No Pi, cloud inference or companion computer is required. The upstream $50–60 hardware estimate is a target, not a verified US cart.

## 1 · Bench first

Use [BOM option A](https://github.com/dorianborian/sesame-robot/tree/main/hardware/bom) for the lower-cost hand-wired version. This assumes soldering tools and basic soldering experience.

- Start with one LOLIN S2 Mini, one 0.96″ 128×64 SSD1306 I²C display, a USB-C data cable and the specified 5 V / 3 A tethered supply. Defer battery hardware.
- Follow [S2 Mini wiring](https://github.com/dorianborian/sesame-robot/tree/main/docs/wiring-guide) and [Arduino firmware setup](https://github.com/dorianborian/sesame-robot/tree/main/firmware). Check the display pin labels against the diagram. Leave the servos disconnected for the first network test.
- Join Sesame-Controller, open http://192.168.4.1/api/status and look for currentFace and currentCommand. On a shared trusted LAN use http://sesame-robot.local/api/status instead. Keep this unauthenticated HTTP API off the public internet.
- In the updated Fibo build, open Chat → + → Sesame robot. Choose the matching network, allow Local Network access and check the connection. Strict Local blocks this connection. Tap Happy and verify the eyes change, then check status again. Acknowledgement alone does not verify physical movement.

## 2 · Print and assemble

- For the P2S, use the [printing guide and STLs](https://github.com/dorianborian/sesame-robot/tree/main/hardware/printing). PLA, two walls, 8–10% honeycomb. Print one joint first to check servo fit. Then complete R1–R4 and L1–L4 v117, internal frame and bottom cover v121, and enclosed top v91. Check top-specific support instructions.
- Gather eight 180° MG90S positional servos with horns, a 5 × 7 cm protoboard, eight 3-pin headers, 22 AWG power wire, 30 AWG signal wire, KCD1 switch, about 40 M2 × 5 mm self-tapping screws and ten M2.5 × 5 mm machine screws. Check the full BOM for consumables.
- Follow the [assembly guide](https://github.com/dorianborian/sesame-robot/tree/main/docs/build-guide) for servo centering and horn orientation. Verify power and ground against the S2 diagram before connecting motors. Test with the body supported, legs clear and power switch accessible.
- Type or dictate **robot wave** and send the message. Check connection, then tap Send wave. Test stand, bow, rest and stop separately. Face choices are happy, sleepy and thinking. Only the selected action goes to the robot.

## 3 · Before walking

Stock walking loops until stopped. Add a firmware timeout that halts motion when refresh messages cease. Verify with legs suspended by disconnecting Wi-Fi and backgrounding Fibo. Keep walking unavailable until both tests pass.
