# Fibo’s first body · Sesame

**Build status** · Sections 1–3 describe the stock-firmware bench prototype. The Sesame-specific controls require the local development build. Section 4 is the implementation plan for the public app.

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

## 4 · Fibo Connected Devices implementation plan

**Goal** — Ship one App Store build. Anyone with a compatible robot can opt in under **Settings → Connected Devices → Add Device**. Sesame will be the first implementation. Without a paired device, Fibo stays an AI assistant with no robot controls in chat, background discovery or local network prompt.

**First milestone** — Pair a Sesame on home Wi-Fi, ask “Fibo, wave,” review the target and action, then tap **Send wave**. Verify that an unrelated device exposing only a display never gets a Wave button.

### What makes a robot compatible?

Use [W3C Web of Things (WoT) Thing Description 1.1](https://www.w3.org/TR/wot-thing-description11/) to describe properties, actions, inputs, security and endpoints. Start with HTTPS and JSON on the local network. WoT describes how to invoke an action. The community needs a shared definition of what each action means.

Publish a versioned **Fibo Robot Profile v1** in this repo with a complete sample Thing Description, request and response fixtures, pairing instructions and a simulator. This is a proposed Fibo convention. Other builders can implement it in firmware or a local bridge without modifying the iPhone app.

| Profile capability | User experience | Sesame implementation |
| --- | --- | --- |
| Read-only `status` | Show current face and motion | Read `currentFace` and `currentCommand` from `GET /api/status` |
| `setFace` | Offer only supported expressions | Send a face-only payload such as `{"face":"happy"}` |
| `wave`, `bow`, `stand`, `rest` | Confirm a single pose on the named robot | Map each action to a command such as `{"command":"wave"}` |
| `stop` | Interrupt motion immediately without confirmation | Prioritize `{"command":"stop"}` over pending actions |

Require status for all devices and Stop for any motion capability. Other actions are optional. Use the validated forms in each device’s description to locate endpoints. Keep Sesame’s path and payload translations in its firmware or bridge. The stock `POST /api/command` endpoint alone does not implement the profile.

### Implementation sequence

#### Phase 1 · Define and test the contract

- [ ] Specify stable capability identifiers, input limits, profile version, error responses and the difference between acknowledgement and completion. Reject unsupported versions and ignore unknown actions.
- [ ] Build two simulated devices, a Sesame with poses and a display-only device. Run both through the same client tests before connecting motors.
- [ ] Refactor the local `Sesame.swift` prototype into a generic device client and a separate Sesame adapter. Keep stock unauthenticated HTTP confined to development bench tests.

**Done when** both simulators produce the correct controls without branching on a product name.

#### Phase 2 · Discover, pair and forget

- [ ] Add the public Settings entry. Start discovery only after the user taps Add Device. Explain local network access before requesting it. Respect Strict Local at the network boundary and offer help if permission is denied.
- [ ] Implement [WoT Discovery](https://www.w3.org/TR/wot-discovery/) on the ESP32 or bridge. Advertise `_wot._tcp` through Bonjour, declare the service in the iOS app and serve the Thing Description at `/.well-known/wot`. Offer a QR code or local hostname when multicast discovery fails.
- [ ] Bind pairing to a physical device using a QR code containing its identity and public key fingerprint. Verify the secure connection, require physical approval, issue a revocable per-phone credential and store it in Keychain. Test TLS memory use on the S2 Mini before deciding whether it needs a bridge.
- [ ] Treat discovery results and device descriptions as untrusted. Limit document size, validate schemas, restrict requests to the selected local device and reject redirects, remote contexts and external action URLs. Never send chat history, model prompts or unrelated credentials.
- [ ] Provide Disconnect and Forget. Disconnect ends active control. Forget also deletes local credentials, requests device-side revocation and explains how to revoke on the robot if it is offline.

**Done when** an unpaired phone cannot issue commands, a changed device identity requires fresh pairing and forgetting removes the device from chat.

#### Phase 3 · Connect chat and controls

- [ ] Replace the unconditional Sesame menu in `ChatView.swift` with controls for paired devices. Generalize `SesameView.swift` to render only recognized, supported actions. Keep setup accessible in Settings.
- [ ] Route explicit voice and text requests through the same validator as manual controls. The model may propose a device, action and arguments. App code checks authorization, capability and input bounds before sending. Never execute instructions embedded in device descriptions.
- [ ] Ask which robot when several match. Show the selected robot and pose for confirmation. Keep Stop reachable during generation and pending requests. Clear queued motion on Stop, disconnect or backgrounding.
- [ ] On timeout, report an unknown result and refresh status. Never automatically replay physical actions. Show “acknowledged” unless the device can verify completion.

**Done when** “wave” works on the paired Sesame after confirmation, unsupported requests send nothing and ordinary chat remains unchanged with no paired device.

#### Phase 4 · Verify safety and prepare for App Review

- [ ] Run the bench sequence above, then repeat over the authenticated profile. Test wrong credentials, stale pairing, lost Wi-Fi, app termination, conflicting controllers and Stop during a pending action.
- [ ] Keep continuous walking out of v1. Before enabling it, enforce an expiring motion command on the robot itself and verify that loss of refresh messages stops the motors without help from the phone.
- [ ] Provide a clearly labeled, offline demo in Connected Devices that exercises the same capability and confirmation flow without moving hardware. Document how third-party builders can run the simulator and compatibility tests.
- [ ] Explain optional hardware support in the app and [App Review notes](https://developer.apple.com/app-store/review/guidelines/). Include the setup path, demo steps, permission rationale and any additional hardware or resources needed for review. Verify a clean install remains useful without hardware.

**Release gate** — Pass the no-device, simulator and physical Sesame tests on iPhone. Confirm that the public build has no personal allowlist, secret activation step or dependency on owning a Fibo-branded robot.
