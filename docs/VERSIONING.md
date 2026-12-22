# Release numbering

Stable **1.33** uses macOS build **84**, Windows FileVersion **1.33.0.0**, Agent **2.13.0** and VPN controller **1.9.0**. Manager preserves the verified 1.8.1 controller for USB network selection.

Substantial changes advance the second number; small fixes add a patch number.
macOS and Windows use the same public release version. Their internal build
numbers do not replace that version. Agent and modem component versions remain
separate and their exact hashes must match the packaged resources.

Each handed-off build receives a new version. Keep previous artifacts, manifests
and verification reports. A version number does not establish hardware testing:
record source identity, build checks, native execution and device operations
separately. The historical local 1.28 hardware report remains a dated prior run.

## Нумерация выпусков

Стабильный выпуск **1.33** включает macOS build **84**, Windows **1.33.0.0**, агент **2.13.0** и контроллер VPN **1.9.0**. Проверенная версия 1.8.1 сохраняется для выбора сети USB.
