# Test fixtures

Ordinary regression suites use synthetic IMEI, CID, EFS and credentials and do
not access a modem. Run them using the commands in [BUILD](../../docs/BUILD.md).

The optional screen-localization tests need firmware fixtures supplied by the
developer. These files must remain outside the public repository and release.
For `ScreenLocalizationTests.swift`, point `ZTE_SCREEN_TEST_ORIGINAL` (B31),
`ZTE_SCREEN_TEST_B28`, `ZTE_SCREEN_TEST_B04` and `ZTE_B27_STOCK_UI` at the
respective stock `zte_topsw_devui` files. The suite verifies the selected patch
and resulting bytes for each model.

For `test_screen_localization.py`, set `ZTE_SCREEN_EVIDENCE` to the root of the
capture directories named in the test. It reads stock and translated files,
original init scripts and historical payloads used for migration tests.
`ZTE_B27_SCREEN_FIXTURES` can select a different B27 capture directory.

Tests requiring OpenSSL use `openssl` from PATH; set `ZTE_OPENSSL` to choose an
OpenSSL 3 executable explicitly.
