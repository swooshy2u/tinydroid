# Tinydroid Studio и режим Solo

Studio 2 добавляет [снимки и BLE](../Hardware/README.md) в новые IPA. Для обновления ранее созданного приложения заново собери IPA из исходного APK.

Studio локально создаёт неподписанный IPA для iPhone из одного APK. Внутри каждого IPA находятся неизменённый APK, исполняемый файл Tinydroid для arm64 и компоненты Android 11 из Tinydroid 0.11.5. Каждый экспорт получает отдельный идентификатор. Повторная сборка создаст новую установку со своими данными.

## На iPhone

1. Скачай Tinydroid-Studio-2.ipa из [релиза](https://github.com/swooshy2u/tinydroid/releases/tag/ios-0.11.5-build.5). Импортируй его в LiveContainer или установи с помощью SideStore.
2. Запусти TD Studio. Для первой проверки уже выбран пример InputProbe. Можно сразу нажать «Собрать IPA».
3. Для своего приложения нажми «Выбрать APK». Подойдёт единый APK. Не выбирай часть набора, XAPK, APKS или ZIP. При желании измени название и выбери картинку в «Файлах». По умолчанию иконка содержит первую букву названия. На иконке остаётся метка TD.
4. Нажми «Собрать IPA», дождись открытия «Файлов» и сохрани результат. Если закрыл выбор папки, нажми «Сохранить IPA». За один экспорт создаётся один IPA. Подписывай каждый IPA отдельно либо импортируй в LiveContainer. В LiveContainer значок появляется в списке контейнера.
5. Открой приложение. При первом старте движок копирует APK в каталог данных. Рабочий стол Android пропускается. Смахни от правого края влево, чтобы показать панель. Слева направо от края — назад. «Заново» перезапускает приложение. При выходе или ошибке Android автоматической повторной загрузки нет.


## Что проверено

Сборки для arm64 скомпилированы на Linux. Проверены структура IPA, зависимости Mach-O, иконки, уникальные идентификаторы и неизменность вложенных APK. Тот же код упаковки на Swift создал два IPA, включая русское название. В извлечённом APK InputProbe на Linux проверены запуск через мост, переключение типов полей, до десяти касаний и поворот. Интерфейс Studio, экспорт через iOS, переподпись и автоматический запуск Solo требуют проверки на iPhone.

Стандартный ZIP ограничивает итоговый IPA размером менее 4 ГБ. Каждый экземпляр содержит около 49 МБ общей среды плюс размер APK. Требуется свободное место для временной копии и распаковки. Проверка структуры APK не устанавливает подлинность или совместимость. Не запускай недоверенные APK и не вводи банковские данные. Для Android-приложения сеть изначально включена. Studio не отправляет файлы на сервер. Использование регулируется LICENSE и NOTICE.

## Сборка из исходников

Для сборки на Mac нужны Xcode, XcodeGen, Python 3 и Rust. Подготовь ios/Resources/image из релиза v0.11.5, как описано в ios/README.md. Выполни команды из корня репозитория.

```bash
rustup target add aarch64-apple-ios
IPHONEOS_DEPLOYMENT_TARGET=16.0 cargo build --locked --release -p tinydroid-ios --target aarch64-apple-ios
(cd ios && xcodegen generate && xcodebuild -project Tinydroid.xcodeproj -scheme Tinydroid -configuration Release -sdk iphoneos -arch arm64 -derivedDataPath build CODE_SIGNING_ALLOWED=NO build)
bash ios/Studio/build.sh
```

Результат — ios/build/Tinydroid-Studio.ipa. Сценарий использует только исполняемый файл из неподписанного Tinydroid.app и образ из ios/Resources/image. Сценарий macOS в этом окружении не запускался.

Для проверки сборщика на Linux нужны Swift, zlib с заголовками и Runtime.td, извлечённый из IPA Studio. Запускай из корня проекта.

```bash
swiftc -swift-version 5 -import-objc-header ios/include/tinydroid_ios.h ios/TinydroidApp/SplitArchive.swift ios/Studio/Composer.swift ios/tests/compose.swift -lz -o /tmp/td-compose
/tmp/td-compose Runtime.td ios/Studio/Assets/InputProbe.apk ios/Studio/Assets InputProbe InputProbe.ipa
unzip -t InputProbe.ipa
```

Тестовая программа применяет готовые PNG из Assets. В интерфейсе Studio PNG создаются на устройстве. Идентификатор при каждой сборке случайный.
