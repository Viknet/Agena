# Notes for App Review

Agena is a browser for two internet protocols that are not the web: Gemini (https://geminiprotocol.net, since 2019, over TLS) and Gopher (RFC 1436, since 1991). It doesn't load web pages, HTML or JavaScript, so there is nothing for WebKit to display. Web links open in the user's default browser.

"Gemini" here is the name of the protocol. The app isn't related to Google's Gemini and contains no AI features.

No account is needed. To try the app:

1. Tap the address bar, type `geminiprotocol.net` and press Go.
2. Open a new tab and choose "Floodgap, a Gopher Hub" on the start page.
3. For input prompts, choose "Search with Kennedy" on the start page and open its search link.

Some Gemini sites use client certificates as accounts. Agena creates such a certificate only when the user asks for it, and keeps it in the keychain.

The app lets people open any address they type, like other browsers, so content isn't under the developer's control. The developer collects no data. All encryption comes from the operating system.
