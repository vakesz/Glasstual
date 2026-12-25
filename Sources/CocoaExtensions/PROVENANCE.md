# Cocoa Extensions provenance

The Swift sources in this directory adapt
[Codeux Software/Cocoa-Extensions](https://github.com/Codeux-Software/Cocoa-Extensions)
at commit `6d956f9a0cad72f08aecbe70b101020e5f6f8fb1`.
They follow this repository's concurrency, formatting and lint rules.

Keep the full source notices, [LICENSE.txt](LICENSE.txt),
[ACKNOWLEDGEMENT.txt](ACKNOWLEDGEMENT.txt) and upstream revision with the code.
String Catalog attribution is in
[LocalizationCatalogNotices.md](LocalizationCatalogNotices.md).

## Sources

| Files | Responsibility |
| --- | --- |
| `FontExtensions.swift` | Font traits. |
| `MenuItemUserInfo.swift` | A string attached to a menu item. |
| `PasteboardExtensions.swift` | The pasteboard's string. |
| `TextViewExtensions.swift` | Text view focus and length. |
| `WindowExtensions.swift` | Window centering and the frontmost sheet. |
| `WorkspaceExtensions.swift` | The name of the application that opens a URL. |
| `CharacterSetExtensions.swift` | Named character sets. |
| `FileSystemExtensions.swift` | Home directory, file existence and display paths. |
| `NumberExtensions.swift` | Number text, port range and sort order. |
| `ColorExtensions.swift` | Color conversion. |
| `DataExtensions.swift` | Hashes as hexadecimal text. |
| `InternetAddressText.swift` | Whether text is an IP address. |
| `StringEncodingList.swift` | The text encodings the system supports. |
| `StringExtensions.swift` | String utilities. |
| `CommandTokenizer.swift` | Command token parsing. |
| `KeychainStore.swift` | Generic-password storage in the process's entitled access group, including the SASL ECDSA signing key, the SASL OAuth bearer token and secure DCC identity items, and the per-run prefix of Debug test and review runs. |
| `Logging.swift` | Framework log identifier. |
| `PortMapper.swift` | Port mapping through DNS-SD. |
| `RegularExpression.swift` | Cached expressions with bounded matching. |
| `SecureTransport/CipherSuitePolicy.swift` | Cipher suite collections and the legacy cipher rules. |
| `SecureTransport/CipherSuiteNames.swift` | Protocol version and cipher suite names. |
| `SecureTransport/CertificateChain.swift` | Certificate chains, trust objects and client identities. |
| `SecureTransport/TransportSecurityErrors.swift` | TLS error descriptions. |
| `SystemSleepState.swift` | System sleep observation. |
| `TrustPanelPresenter.swift` | Certificate trust sheet and the accessibility identifiers of its answer buttons. |

The `CocoaExtensions` framework compiles every file except `SecureTransport`.
The `ConnectionCore` static library compiles that folder without
`TransportSecurityErrors.swift` and its String Catalog, which the connection
host and the unit tests compile themselves.

## Third-party attribution

These notices appear in full in the corresponding source files:

- `SecureTransport/CipherSuiteNames.swift` includes cipher-suite naming derived
  from Chromium's `ssl_cipher_suite_names.cc`, copyright 2013 The Chromium
  Authors, under the 3-clause BSD license.
- `FontExtensions.swift`, `MenuItemUserInfo.swift`,
  `PasteboardExtensions.swift`, `TextViewExtensions.swift`,
  `WindowExtensions.swift`, `WorkspaceExtensions.swift`,
  `DataExtensions.swift`, `InternetAddressText.swift`,
  `StringEncodingList.swift` and `StringExtensions.swift` carry the LimeChat
  notice, copyright 2008 - 2010 Satoshi Nakagawa, under the New BSD License.
- `PortMapper.swift` includes Apple sample code, copyright 2007 Apple Inc.,
  under the license in its header.
