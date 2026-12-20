# Steve Privacy Policy (Draft)

Last updated: 2026-12-17

TODO: [Production Asset] Replace the contact placeholder with a public support
email, host this policy at a public URL, and put that URL in App Store Connect.

Steve is a voice assistant for iPhone, iPad, and Mac. This policy explains what
data Steve handles and where it goes.

## Data Steve does not collect

- Steve has no account system, no ads, and no analytics or tracking SDKs.
- The developer does not collect your conversations, voice recordings,
  location, calendar, contacts, or API keys.

## On-device processing

- Speech recognition prefers on-device processing. Microphone audio is used to
  transcribe your request and is not sent to your cloud endpoint.
- Conversations, avatar settings, and plugin settings are stored on your device.
  You can clear conversation history in the app.
- When you are signed in to iCloud, conversation history may sync through your
  private iCloud CloudKit database. Apple handles that data under Apple's terms.

## Optional cloud AI (bring your own key)

- Cloud inference is off by default. It works only when you select hybrid mode,
  enable cloud fallback, and save an API key.
- If enabled, only text prompts, recent conversation text, and tool results are
  sent to the OpenAI-compatible endpoint you configure. No audio is sent.
- The API key is stored in the device Keychain. It is sent only to the endpoint
  you configure. Changing the endpoint removes the saved key.
- The operator of the endpoint you choose receives the request and handles it
  under their own privacy policy. In On-Device Only mode, Steve makes no
  inference network requests.

## Built-in tools

- Weather uses Apple WeatherKit when available. Otherwise Steve returns clearly
  labeled simulated data. WeatherKit data is shown with Apple Weather
  attribution.
- Web search uses DuckDuckGo or a custom endpoint you configure, and sends the
  search query to that service.
- Messages and email open drafts in the system composer for you to review and
  send. Steve never sends them silently.
- Calendar, reminders, contacts, location, microphone, and speech permissions
  are requested only when you use the matching feature.

## Model downloads

- Local MLX models download once from Hugging Face when you choose to load one.
  Hugging Face receives your IP address as part of that download.

## Contact

TODO: [Production Asset] Add the public support email or contact page here.
