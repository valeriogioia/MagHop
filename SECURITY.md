# Security policy

MagHop is a messenger, so we take security reports seriously. Thank you for helping keep its users safe.

## Reporting a vulnerability

Please report vulnerabilities privately. **Do not open a public issue, discussion, or pull request** for a security problem.

Use either of these channels:

- **GitHub private vulnerability reporting:** open the repository's *Security* tab and choose *Report a vulnerability*.
- **Email:** write to [security@maghop.app](mailto:security@maghop.app).

Please include:

- a description of the problem and its impact;
- the affected version or commit;
- steps to reproduce, or a proof of concept (for example the bytes of a malformed packet);
- any suggested fix, if you have one.

We aim to acknowledge a report within 7 days and to keep you informed while we work on a fix. Please give us a reasonable time to release a fix before you disclose the problem publicly. We are happy to credit you in the release notes unless you prefer to stay anonymous.

## Scope

Reports are especially welcome in these areas:

- **Protocol parsing:** handling of untrusted bytes from the network in `RNSKit` and `MessengerCore` (HDLC framing, packets, announces, MessagePack, LXMF messages, links, resources and attachments), such as crashes, out-of-bounds reads, unbounded memory use, or acceptance of forged data.
- **Cryptography:** encryption, signatures, key derivation, tokens, delivery proofs, and stamps, including deviations from the Reticulum and LXMF reference implementation that weaken security.
- **Identity storage:** protection of the private key in the Keychain, and the encrypted identity backup file format.
- **App lock:** any way to read messages or use the app while it is locked.

Out of scope:

- problems in the Reticulum or LXMF protocols themselves, or in the Python reference implementation (please report those upstream);
- problems that need a jailbroken or already compromised device;
- metadata that the Reticulum network exposes by design, such as announces.

## Supported versions

Only the latest release receives security fixes. Please check that the problem still exists in the latest release, or on the `main` branch, before you report it.
