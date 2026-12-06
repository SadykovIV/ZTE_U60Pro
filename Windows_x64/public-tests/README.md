# Public Windows checks

These fixtures use synthetic values and fake transports. They neither connect
to a modem nor exercise real profile mutations. The UI tests cover the production Avalonia window with a fake modem. The preview harness can run on macOS arm64 or Windows x64. See the [UI smoke instructions](../ui-smoke/README.md).

From the repository root, with public resources already built and synced:

```sh
python3 Windows_x64/sync_public_resources.py --check
dotnet run --project Windows_x64/tests/WindowsCoreTests.csproj
dotnet run --project Windows_x64/research-tests/ResearchTests.csproj
dotnet run --project Windows_x64/card-recovery-tests/CardRecoveryTests.csproj -- "$PWD"
dotnet run --project Windows_x64/esim-tests/EsimTests.csproj
dotnet run --project Windows_x64/card-recovery-pages-tests/PageTests.csproj
dotnet run --project Windows_x64/tests-ui/DiagnosticUiTests.csproj
```

For screen localization, `python3 Windows_x64/tests/run_screen_localization.py` runs synthetic installs by default. Set any of `ZTE_SCREEN_TEST_ORIGINAL` (B31), `ZTE_SCREEN_TEST_B28`, `ZTE_SCREEN_TEST_B04` or `ZTE_B27_STOCK_UI` to an original UI file to check its full input and patched output in memory. Each capture is independent.

The backup test uses only `test-only-backup-key-suffix`. Launcher tests check
old public VPN status-only recognition, refusal of unknown agents before VPN
writes, exact preserved page order, atomic guards and the preparation credential retention between actions and clearing when the target changes. eSIM tests include 51 allowlisted component codes,
framed RPC, manual input, synthetic QR images and confirmation/secret cleanup.

After publishing with `Windows_x64/build.ps1`:

```sh
python3 Windows_x64/public-tests/verify_package.py \
  --output .build/windows/package-verification.json
```

The verifier checks compiled input hashes, exact resource coverage, current
Mac/Windows pins, PE x64, every ZIP entry and CRC. It refuses private-only
payload filenames and workspace paths in the EXE. Generated test results and
preview PNGs are excluded from source tracking.
