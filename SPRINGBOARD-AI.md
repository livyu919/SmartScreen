# SmartScreen 1.6.1: plugin-owned AI credentials and image OCR

The AI address, model, prompt, model cache, and provider controls are managed in the SmartScreen preference pane. API keys are written by the preference pane through the authenticated local XPC service into the dedicated `com.user.smartscreen.translation` Keychain access group. The service and the SpringBoard tweak share this same group. SpringBoard reads the key directly with `SSSBReadPluginAPIKey` and uses `NSURLSession` for model-list, connection-test, chat, and image requests.

The local service remains the trust boundary for front-app requests, model configuration, key writes, and result validation. The request mailbox contains only endpoint/model/prompt/content, never the API key. XPC replies are accepted only from an Apple platform process signed as `com.apple.springboard` and matched to a pending request UUID. HTTP redirects are disabled; sessions are ephemeral and do not store cookies, cache, or URL credentials.

The jailbreak package signing pipeline must preserve the shared Keychain entitlement for both the service and tweak. Preference settings already use the authenticated service to write keys. This revision changes the secret's storage scope to the dedicated shared group; re-enter the API key once after installing if the previous key was saved under the old Keychain account.

Source only; compile and device validation are still required. Verify the tweak and service carry the shared entitlement, SpringBoard can read the plugin Keychain item, XPC audit-token checks pass on the target bootstrap, and mailbox ownership/path behavior is correct for the mobile UID. No claim of runtime success is made before that test.
