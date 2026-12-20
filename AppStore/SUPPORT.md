# Steve Support (Draft)

TODO: [Production Asset] Host this page at a public URL and replace the contact
placeholder with a real support email before App Store submission.

## Frequently asked questions

### Does Steve work offline?

Yes, when a local AI model is ready. Apple Intelligence or an MLX local model can
answer without cloud inference. Local MLX models download once from Hugging
Face. Cloud fallback is optional and off by default.

### Who hears my voice?

Speech recognition prefers on-device processing. Steve never sends microphone
audio to your cloud endpoint. If you enable cloud BYOK, only text requests go
to the endpoint you configure.

### How do I add my own API key?

Open Settings → Cloud (BYOK), enter an OpenAI-compatible base URL, model, and
key, then save. Remote URLs must use https://. Plain http:// works only for
localhost or a private network. Changing the base URL removes the saved key.

### Why does Steve ask before some actions?

Steve asks for approval before creating calendar events or reminders, opening a
message draft, or opening a link. The prompt shows the exact action. If you do
not answer, the action is denied. You can turn this off in Settings → Action
Safety.

### Why is weather sometimes simulated?

Live weather needs the WeatherKit capability in a signed build. Until then
Steve labels simulated weather clearly in the answer.

### How do I reset permissions?

Open the system Settings app → Privacy & Security and change Microphone,
Speech Recognition, Location, Calendars, Reminders, or Contacts for Steve.

## Contact

TODO: [Production Asset] Add the public support email or contact page here.
