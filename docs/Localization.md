# Translating PhonoCove

[English home](../README.md) · [Development](Development.md) · [简体中文](../README.zh-CN.md)

## How language selection works

The Language picker in General settings uses the app’s own macOS language preference. Changes take effect at the next launch. [AppLanguage](../Sources/App/Localization.swift) resolves the first preference, including region variants of Simplified Chinese. English is the development language and the fallback for unsupported preferences and missing translated strings.

## Update a message

1. Give the message a stable key, such as `menu.addMusic`. Use `L("menu.addMusic")` in Swift.
2. Add matching entries to [English](../Resources/en.lproj/Localizable.strings) and [Simplified Chinese](../Resources/zh-Hans.lproj/Localizable.strings). Keep the files in UTF-8. Use the separate InfoPlist.strings tables for system permission messages.
3. Pass runtime data as arguments. Numbered placeholders such as `%1$@` and `%2$@` can move with the grammar. Keep the type and order of numeric format specifiers used in diagnostics.
4. Run `./Tests/Localization/run.sh` and `./Tests/Bench/run.sh`. Check narrow windows, menu labels, safety prompts, long device names and the output panel.

Keep metadata, search aliases, file paths, identifiers, media tags and saved values independent of the display language. A language change must never rename the library or create a second copy of it.

Use `PhonoCove.app` in build commands for every language. Keep the default bundle name in `Info.plist` aligned with the filename. Localize `CFBundleDisplayName` and `CFBundleName` in each language’s `InfoPlist.strings` to match `app.name` in `Localizable.strings`. The release package checks these names after extraction.

## Add a locale

Create a new `.lproj` directory in Resources with both string tables. Register the language in Info.plist, AppLanguage, the Language picker in General settings and the build script. Extend the resolution and formatting tests and include the tables in the public manifest. Verify fallback from a language outside the supported set.
