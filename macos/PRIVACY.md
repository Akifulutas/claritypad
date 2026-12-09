# Privacy Policy for ClarityPad

**Last updated: November 17, 2026**

## Overview

ClarityPad is committed to protecting your privacy. This privacy policy explains how ClarityPad handles your data and what information (if any) we collect.

## The Short Version

**ClarityPad collects ZERO personal data. None. Nada. Nothing.**

We believe your files and data are yours and yours alone. ClarityPad is a simple Markdown viewer that runs entirely on your device, offline, with no internet connection required for core functionality.

---

## Detailed Privacy Information

### Data Collection

**ClarityPad does not collect, store, or transmit any personal information.**

Specifically, ClarityPad does NOT collect:
- Your name, email, or contact information
- File names or file contents
- Usage statistics or analytics
- Device information
- Location data
- Cookies or tracking data

### File Access

ClarityPad works with the files **you open**, and with what those files point to.

- It reads the Markdown file you open, the local images that file references, and another Markdown file when you click a link to it
- If you use File > Open Folder, it reads the names of the files and folders inside the folder you choose to list its Markdown files in the sidebar, keeps that list current while the folder is open, and remembers the folder on your Mac until you close it. A file from the list is read only when you click it.
- It writes to a file only when you ask it to: saving your changes in Source Edit writes to the document you are editing; "Save a Copy" and "Export as PDF" write where you choose
- Your settings, the list of recent documents and any custom themes you add are stored on your Mac
- The Mac App Store version also notes on which days you open documents, so it asks for a rating at most once per version. This stays on your Mac and is never sent anywhere.
- Remote images you view may be kept in the standard macOS network cache on your Mac
- File contents are never transmitted over the internet and never uploaded to any server

### Network Access

ClarityPad requests **Outgoing Network Connections** permission for the following limited purposes:

1. **Remote Images:** If your Markdown file contains images hosted on the internet (e.g., `![Image](https://example.com/image.png)`), ClarityPad will fetch those images to display them, using Apple's native `URLSession` API. Images embedded in the file itself (`data:` URLs) are decoded locally and need no network.

2. **Check for Updates (GitHub / Homebrew version only):** When you choose "Check for Updates...", ClarityPad asks GitHub's public API (api.github.com) for the latest release number. Nothing about you or your files is sent. The Mac App Store version gets updates through the App Store instead.

3. **Support Links:** The app may contain optional support links that open your browser. No data is transmitted - this simply opens a web page.

4. **Help Links:** The Help menu contains links to the ClarityPad GitHub repository. Clicking these opens your browser; no data is transmitted by ClarityPad.

**ClarityPad does NOT:**
- Track which images you view
- Log network requests
- Send any data to our servers (we don't have servers!)
- Use analytics services
- Use advertising networks

### Third-Party Services

ClarityPad does not use any third-party services, analytics frameworks, or tracking code.

The only external interactions are:
- **Optional Support Links** - if you click a support link, your browser opens the destination website under its own privacy policy.
- **Tip Jar** (Mac App Store version only, optional) - tips are processed by Apple's in-app purchase system.
- **Donation goal on qmd.app** - the website (not the app) shows a donation total. When Buy Me a Coffee or Ko-fi notify qmd.app about a donation, only the amount, currency, date and the platform's transaction ID are stored - never names, email addresses or messages.

### What ClarityPad Can Access

ClarityPad is distributed in two builds, and macOS limits them differently.

**Mac App Store build** - runs in the macOS App Sandbox with these permissions:

| Permission | Purpose |
|------------|---------|
| **User Selected File (Read/Write)** | To read the Markdown files you open and to save your Source Edit changes to them |
| **App-Scoped Bookmarks** | To remember a folder you allowed or opened, so images next to your documents keep loading and an opened folder's list is there next time |
| **Outgoing Network Connections** | To fetch remote images from URLs in your Markdown files |
| **Printing** | To print and export to PDF |

It cannot read anything else unless you grant access to a folder when macOS asks.

**GitHub / Homebrew build** - signed with a Developer ID and notarized by Apple, but **not sandboxed**. It can read the files your user account can read, which lets images next to a document and linked Markdown files open without extra prompts. macOS still asks for your permission before any app reads protected folders such as Desktop, Documents or Downloads. This build also contacts GitHub when you choose "Check for Updates".

Neither build accesses:
- Your contacts, calendar, or location
- Your camera, microphone, or photos
- Files other than the documents you open, what they reference, the names of the files in a folder you open, and ClarityPad's own settings and themes

### Open Source

ClarityPad is **fully open source**. You can review the entire codebase at:

**https://github.com/Akifulutas/claritypad**

See for yourself—there's no analytics, no tracking, no sneaky code. Just a simple Markdown viewer.

### Changes to This Policy

If we ever change this privacy policy (e.g., if we add optional features that require data collection), we will:

1. Update the "Last updated" date at the top
2. Notify users via the GitHub repository
3. Require explicit opt-in for any new data collection

### Data Security

Since ClarityPad doesn't collect data, there's no data to secure. Your Markdown files remain on your device and are processed entirely locally.

### Children's Privacy

ClarityPad does not knowingly collect any information from anyone, including children under 13. Since we collect zero data, the app is safe for all ages.

### International Users

ClarityPad works the same everywhere. We don't collect data from users in any country.

### Contact

If you have questions about this privacy policy, please:

- **Open an issue:** https://github.com/Akifulutas/claritypad/issues
- **Email:** [Contact information will be added when available]

### Your Rights

You have the right to:
- Use ClarityPad without providing any personal information (which is exactly how it works)
- Know what data we collect (zero)
- Request deletion of your data (there is no data to delete)

---

## Summary

| Question | Answer |
|----------|--------|
| Does ClarityPad collect my data? | **No** |
| Does ClarityPad use analytics? | **No** |
| Does ClarityPad track me? | **No** |
| Are my files sent to a server? | **No** |
| Can ClarityPad work offline? | **Yes** (except for remote images in your Markdown and Check for Updates) |
| Is the code open source? | **Yes** - https://github.com/Akifulutas/claritypad |

---

**ClarityPad respects your privacy because we believe software should serve you, not spy on you.**

If you appreciate privacy-focused software, consider [supporting ClarityPad](https://buymeacoffee.com/bsroczynskh) ☕
