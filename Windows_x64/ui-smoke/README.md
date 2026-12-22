# Проверка интерфейса без модема

Тест открывает настоящее окно Avalonia на тестовом сервисе. Он обходит 9 страниц и 20 подразделов, переключает RU/EN, проверяет каталог и установленные пакеты, выбор файлов SSH, ссылки в разделе «О программе», доступность диагностики без SSH и открытие, отмену и повторное подключение терминала. Двенадцать снимков, включая результаты проверки возможностей на тестовых данных, сохраняются в `Windows_x64/dist/ui-preview`. Путь можно передать первым аргументом теста.

На macOS arm64 из корня проекта:

```sh
dotnet build Windows_x64/src/ZteImeiStudio.Windows.csproj -c Debug \
  -p:RuntimeIdentifier=osx-arm64 -p:RuntimeIdentifiers=osx-arm64 \
  -p:SelfContained=false -p:PublishSingleFile=false -p:EnableRuntimePackDownload=false \
  -p:NuGetLockFilePath="$PWD/Windows_x64/ui-smoke/host.packages.lock.json" -p:RestoreLockedMode=true
dotnet run --project Windows_x64/ui-smoke/UiSmoke.csproj -p:RuntimeIdentifier=osx-arm64 \
  -p:EnableRuntimePackDownload=false
```

В Windows из корня проекта:

```powershell
dotnet build Windows_x64/src/ZteImeiStudio.Windows.csproj -c Release -r win-x64
dotnet run --project Windows_x64/ui-smoke/UiSmoke.csproj -c Release -r win-x64
```

Тест использует управляемую сборку приложения из той же конфигурации и среды выполнения. Для запуска на компьютере без SDK можно собрать тест командой `dotnet publish Windows_x64/ui-smoke/UiSmoke.csproj -c Release -r win-x64 --self-contained true` и запустить полученный `UiSmoke.exe` в Windows. Драйвер USB, выбор файлов в системном диалоге и интерактивный запуск portable EXE проверяются отдельно.
