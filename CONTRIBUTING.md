# Contributing

Thank you. Issues and pull requests are welcome, in English or Italian. Ideas can also go to contatti@wellcraft.eu.

## Before you start

- For anything larger than a small fix, open an issue first.
- Never include real health data, yours or anyone else's, in code, tests, issues or screenshots. Use invented cases.
- Health and Journal screens record and show data. They do not interpret, score or advise.
- No third-party Swift libraries and no tracking. A new Rust dependency needs a reason and a permissive licence.
- Code comments and messages are mostly in Italian; follow the style of the file you edit. The app ships in Italian and English.

## Checks

Run what your change touches. To build the apps see the [README](README.md).

```bash
cargo test --manifest-path core/Cargo.toml
```

```bash
cargo test --manifest-path relay/Cargo.toml
```

```bash
python3 scripts/controllo-localizzazione.py
```

`search_stays_under_20_ms` is a timing test: it can fail on a slow or busy machine.

## Licence

Contributions, code and data alike, are accepted under the [Mozilla Public License 2.0](LICENSE), the licence of the project. Third-party data keeps its own licence: list it in [data/NOTICE](data/NOTICE). The WellCraft name and logo are not licensed and stay reserved.
