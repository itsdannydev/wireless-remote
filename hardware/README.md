# Hardware (planned)

This is where the ESP32 build will go. The phone app and PC agent already
speak a protocol (newline-delimited JSON, see the root README) that an ESP32
can implement. Two options:

1. **ESP32 as a USB/BLE HID dongle**: the phone talks to the ESP32, and the
   ESP32 shows up on the PC as a regular keyboard and mouse. The PC needs no
   agent for pointer, keys or media. Scripts would still need the agent.
   - The original ESP32 has Bluetooth Classic, so it can advertise the same
     RFCOMM service UUID (`7a3e1c52-6f0b-4b8e-9d21-5c4f0e8a9b13`) and the
     current app works unchanged. It has no native USB, though, so it would
     have to act as a BLE HID device toward the PC.
   - The ESP32-S3 has native USB HID but is BLE-only, so the app needs a BLE
     transport first (planned).
2. **Standalone remote**: physical buttons, an encoder for volume, and so on,
   sending the same messages to the PC agent.
