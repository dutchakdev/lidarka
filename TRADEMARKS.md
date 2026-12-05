# Trademark policy

The code of Lidarka is open source under the [Apache License 2.0](LICENSE). The **brand is not**: the name «Lidarka», the app icon, the logo and the visual identity that goes with them are not licensed with the code. Section 6 of the Apache License says so too: it grants no right to use the licensor's trade names or marks.

This is the same approach Firefox and Signal take: fork the code freely, but ship it under your own name.

## You may

- Fork, modify and redistribute the code under Apache-2.0.
- Say truthfully that your project is based on Lidarka, or is a fork of it ("based on Lidarka", "a fork of Lidarka").
- Use the name to refer to the official app, for example in articles, reviews, tutorials and links.
- Build and run unmodified or modified copies for yourself, for development and testing.

## You may not, without written permission

- Publish a build, modified or not, on the App Store, TestFlight (public link) or any other store under the name «Lidarka», or a confusingly similar name, or with the Lidarka icon or logo.
- Use the name, icon or logo in a way that suggests your project, product or service is the official Lidarka or is endorsed by its maintainers.

## Shipping a fork to the App Store

Before you ship, rename it:

1. Choose a different name and a new icon. Replace `design/app-icon-1024.png`, the app icon assets and the name everywhere users see it (display name, App Store listing, About screen, website).
2. Use your own bundle id and team: put `LK_BUNDLE_ID` and `LK_TEAM_ID` in `config/app-ids.local.conf` (see [CONTRIBUTING.md](CONTRIBUTING.md)). The official bundle id belongs to the official App Store record.
3. Keep the `LICENSE` and `NOTICE` files and the copyright notices, as the Apache License requires.

## Questions

Not sure whether your use is fine? Ask in a [GitHub issue](https://github.com/dutchakdev/lidarka/issues).
