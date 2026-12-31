---
title: Fibo Privacy Policy
---

# Fibo Privacy Policy

Last updated: December 30, 2026

Fibo is a personal AI assistant that runs primarily on your device (iPhone, iPad, or Mac).
By default, AI inference runs on your device and your chats stay on your device.

## What stays on your device

- Your chats with Fibo
- Downloaded local AI models (if you choose to download one)
- Your settings, saved memories, notes, journals, and local indexes
- Backups you make in the app. Backups are encrypted.
- API keys and Google sign-in tokens (stored in the system Keychain)

We do not run a server that collects your chats.
We do not sell your data. We do not show ads. We do not track you.

## AI processing options

Fibo supports three AI engines that you can switch between in **Settings → AI Engine**:

- **Apple Intelligence (default on supported devices).** Uses Apple's on-device Foundation Models framework (iOS 26+) with no model download. Processing stays on your device.
- **Local MLX models (offline).** Open-source models you choose to download from Hugging Face run entirely on your device. Your chats are not sent to Hugging Face.
- **Bring-your-own cloud AI provider (optional).** If you add your own API key (for example OpenAI, Anthropic, Google Gemini, or a custom OpenAI-compatible endpoint), the prompts and relevant context needed to answer your request are sent directly from your device to that provider using your key, under that provider's own privacy policy. Fibo never receives your API key or prompts.

You can turn on **Strict Local mode** in Settings to block optional network requests (including Google integrations, web search, and cloud AI providers) while keeping on-device AI available.

## What can leave your device, only if you turn it on

Fibo works with no account and no sign-in.
Some features are optional and send data out only when you use them:

- **Model download.** When you download a local AI model, the app fetches the model files from Hugging Face. Your chats are not sent.
- **Web search.** If you ask Fibo to search the web, your search words go to the search provider used (for example Wikipedia, DuckDuckGo, or Tavily if you configure your own Tavily API key). When you paste a URL to summarize, the app fetches that page.
- **Location (nearby stores & places).** Only when you ask Fibo to find nearby stores or places, the app requests your current location once ("When In Use") to run a nearby search through **Apple Maps**. Your location is not tracked in the background and is not stored by Fibo.
- **Gmail and Google Drive.** If you connect Google, Fibo uses read-only access (`openid`, `userinfo.email`, `gmail.readonly`, `drive.readonly`) to answer your questions about your emails and files. Fibo cannot send email or modify or delete your Drive files. Your Google tokens are stored in the system Keychain. You can disconnect at any time in Settings, and you can revoke Fibo's access in your Google Account settings.
- **Voice.** If you use voice input, the app uses your microphone and Apple Speech Recognition to turn speech into text only while you are speaking.
- **Calendar and reminders.** If you allow it, Fibo reads and creates calendar events and reminders on your device to help you plan.
- **Face ID.** If you enable Face ID lock, Face ID is handled by iOS. Fibo never sees your biometric data.

## Google API Services User Data Policy (Limited Use)

Fibo's use and transfer to any other app of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the **Limited Use** requirements:

- Fibo accesses Gmail and Google Drive data solely to provide and improve user-facing features you explicitly request (searching, summarizing, and answering questions about your own messages and files).
- Fibo does **not** use Google user data for advertising, does **not** sell or transfer it to data brokers or third parties (except to a cloud AI provider you personally configure with your own API key when you ask a question that requires that context), and does **not** allow humans to read it except when necessary for security, legal compliance, or with your explicit consent.
- Google user data is **never** used to train, fine-tune, or improve any shared or generalized AI or machine-learning model.
- Deleting chats or saved items in Fibo removes their local copies from the app; disconnecting Google stops further reads and clears stored tokens from the Keychain.

## Children

Fibo is not made for young children. AI chat can produce open-ended text.

## Changes

If this policy changes, we will update this page and change the date at the top. Material changes may require renewed acceptance in the app.

## Contact

Questions about privacy: fibo.ai.app.support@gmail.com
