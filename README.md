# Welcome Home

Alexa says "Welcome home" when a family member's phone joins the Wi-Fi.

A PowerShell script polls your local UniFi console for connected devices. When
a phone that has been gone for a while (default 10 minutes) reconnects, it uses
[Voice Monkey](https://voicemonkey.io) to make an Echo speak. Quiet hours
suppress announcements at night.

## Setup

You need two keys: a **UniFi API key** (to see who is on the Wi-Fi) and a
**Voice Monkey token** (to make the Echo talk).

### 1. Make your config file

Copy the template. `config.json` is git-ignored so your keys never get uploaded.

```powershell
Copy-Item config.example.json config.json
```

### 2. Get the UniFi API key

1. In a browser, open your console's local address (usually `https://192.168.1.1`)
   and sign in with an **administrator** account.
2. Open the **UniFi Network** app, then go to **Settings → Control Plane → Integrations**.
3. Click **Create API Key**, name it (for example `WelcomeHome`), and create it.
4. **Copy the key right away.** UniFi shows it only once.

The key must come from the console itself. Keys from **unifi.ui.com** (cloud /
Site Manager) won't work. You need UniFi Network 9.x or newer. Menu names can
change between versions, so if the path doesn't match, look for "Integrations"
or "API" under Settings.

In `config.json`:
- `UnifiHost`: your console's IP, e.g. `192.168.1.1`
- `UnifiApiKey`: the key you just copied

### 3. Get the Voice Monkey token and device ID

1. Sign up at [voicemonkey.io](https://voicemonkey.io) and link the Voice Monkey
   skill in the Alexa app.
2. In the Voice Monkey dashboard, open **API Tokens** and copy your token.
   Use a **v3** token. Older v2 tokens fail with a 401 error.
3. Find your Echo's device ID on the **Speakers** page
   (`app.voicemonkey.io/speakers`).

In `config.json`:
- `VoiceMonkeyToken`: your token
- `VoiceMonkeyDevice`: the Echo's device ID

If you can't find the device ID, list your devices with the token:

```powershell
Invoke-RestMethod "https://api-v3.voicemonkey.io/devices?token=YOUR_TOKEN"
```

### 4. Add the people to watch

For each person, add their phone's Wi-Fi MAC address. You can find it in the
UniFi Network app under **Client Devices**.

```json
"People": [
  { "Name": "Alex", "Mac": "aa:bb:cc:dd:ee:ff", "Message": "Welcome home, Alex!" }
]
```

iPhones and Androids use a **private (random) MAC per Wi-Fi network** by
default. Use the MAC UniFi shows for the phone, not the one printed in the
phone's About screen, and keep "Private Wi-Fi Address" set to **Fixed**
(iOS 18+) or **Off** for your home network so it doesn't change.

### 5. Test it, then run it

```powershell
.\WelcomeHome.ps1 -Test   # checks UniFi, shows who is home, Echo says a test line
.\WelcomeHome.ps1         # start watching (Ctrl+C to stop)
```

## Other settings (config.json)

| Setting | Default | Meaning |
|---|---|---|
| `PollSeconds` | 30 | How often to check UniFi |
| `AwayMinutes` | 10 | How long a phone must be gone before it counts as "away" |
| `QuietStart` / `QuietEnd` | 22:30 / 06:30 | No announcements in this window |
| `Voice` / `Chime` | empty | Optional Voice Monkey voice and chime |
