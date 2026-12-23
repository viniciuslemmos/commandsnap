**English** · [Português](CONTRIBUTING.pt-BR.md) · [Español](CONTRIBUTING.es.md)

# Contributing to CommandSnap

Bug reports, ideas, translations and code are all welcome, in English, Portuguese or Spanish.

## Bugs and ideas

[Open an issue](https://github.com/viniciuslemmos/commandsnap/issues/new/choose), after checking that there isn't one already. Issues are public, so make sure your screenshots don't show anything private.

## Security

If you find a security or privacy problem, don't open an issue. Write to contato@artmidiasolucoes.com.br so it can be fixed before it's made public.

## Code

For anything beyond a small fix, open an issue first so we can agree on the approach before you spend time on it.

1. Fork the repository and create a branch.
2. Build and run the app as described in the [README](README.md#build).
3. Make your change and run `swift test`.
4. Open a pull request, explaining what changes and why.

What we look for:

- **Native interface.** Use Apple's components and follow the behavior people expect on a Mac.
- **Three languages.** All interface text goes in `Resources/Localizable.xcstrings`, in English, Portuguese and Spanish. A test fails if a translation is missing. If you don't speak one of them, ask for help in the pull request.
- **English** in code, comments and commit messages.
- **Core and app kept apart.** Logic that doesn't need the interface goes in `CommandSnapCore`, with tests.
- **Privacy.** Captures never leave the Mac.
- **Few dependencies.** Discuss any new one in an issue first.

## Contributor License Agreement

Before we accept your first pull request, you need to agree to the [Contributor License Agreement](docs/legal/CLA.md). You keep the rights to your work, and allow it to be used in CommandSnap, including in a paid edition. What we accept into the public edition stays available as open source.

To agree, post this comment on your pull request:

> I have read the CommandSnap Contributor License Agreement, version 1.0, and I agree to it.

You only need to do this once per version of the agreement.

## Your own version

You can distribute a modified version under the [GPLv3](LICENSE), with a different name and icon. See the [trademark policy](docs/legal/TRADEMARKS.md).
