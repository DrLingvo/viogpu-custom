# viogpu-custom

Кастомизация открытого драйвера **viogpudo** (virtio-gpu DOD из
[virtio-win](https://github.com/virtio-win/kvm-guest-drivers-windows)) и
**ответная часть в QEMU**, чтобы в Windows-госте получить рабочий экран с:

1. **гамма-рампом** (GPU_CAPABILITIES) — корректная заглушка: драйвер объявляет
   `Gamma_Rgb256x3x16` и принимает рампу `RGB256x3x16`, возвращая `SUCCESS`, но не
   перекрашивает кадры;
2. **нормальным именем адаптера** (DEVICES) — строка в INF, напр. `Intel(R) UHD Graphics 630`;
3. **не-virtio PCI-идентификаторами** (DEVICES) — первичные `VEN/DEV` уводятся от
   `1AF4:1050` на бесконфликтную пару (по умолчанию `1AF5:1050`), subsystem опционально
   читается «как Intel»;
4. **совпадающими Hardware ID в .inf** (DEVICES) — INF цепляется по новым `VEN/DEV`.

Это **аддон**: ничего из realpc-clean-build он не ломает. QEMU-часть — новые
опциональные свойства устройства (по умолчанию выключены), драйвер и INF — чисто
гостевые.

> Для отладки драйвер **тест-подписывается** (на отдельной «грязной» VM с test
> signing). Чистый гость с Secure Boot — отдельный, финальный шаг (EV + attestation).

## Конфигурация

Все параметры — в одном файле [`config.env`](config.env): `VEN/DEV`, subsystem,
имя адаптера, пины апстрима. Меняешь там — остальное подхватывается.

## Что где меняется

| Что | Где | Как |
| --- | --- | --- |
| Гамма + гейт распознавания по `VEN/DEV` | `viogpudo.cpp`, `viogpu_pci.h` | `patches/viogpu/0001-*.patch` |
| Имя адаптера, Hardware ID, строка в app | `viogpudo.inx`, `viogpu_pci.h`, `GpuAdaptersMgr.cpp` | `scripts/apply-identity.sh` (из `config.env`) |
| Override первичных/subsystem PCI ID | `virtio-gpu-pci.c/.h` | `patches/qemu/0001-*.patch` |

## Сборка (CI)

GitHub Actions — три воркфлоу:

- **lint** — shellcheck + проверка, что оба набора патчей ложатся на пины апстрима.
- **qemu** — собирает QEMU с патчем и проверяет, что `virtio-gpu-pci` отдаёт новые
  свойства.
- **driver** — на Windows через EWDK собирает и тест-подписывает `viogpudo`.
  Требует переменную репозитория `EWDK_ISO_URL` (Settings → Variables).

## Сборка (локально)

```bash
# QEMU (Linux host)
bash scripts/build-qemu.sh
```

```powershell
# Driver (Windows, внутри EWDK build env)
pwsh -File scripts/build-driver.ps1 -Configuration Release -Arch x64
```

## Запуск: ответная часть в QEMU

Standalone-тест (вне Proxmox):

```bash
qemu-system-x86_64 ... \
  -device virtio-gpu-pci,x-pci-vendor-id=0x1AF5,x-pci-device-id=0x1050,x-pci-sub-vendor-id=0x8086,x-pci-sub-device-id=0x2212
```

В Proxmox значения те же; устройство добавляется через `args:`-фрагмент
(`vga` остаётся за realpc по контракту), чтобы установка была аддоном.

## Установка в ГОСТЕ (тестовая VM, admin)

```cmd
bcdedit /set testsigning on
certutil -addstore -f Root  viogpu-custom-test.cer
certutil -addstore -f TrustedPublisher viogpu-custom-test.cer
```

Перезагрузить гость, затем установить `.inf` (ПКМ → Install, или `pnputil /add-driver viogpudo.inf /install`).

## Апстрим и лицензии

Репозиторий содержит только патчи и скрипты; сборка подтягивает апстрим на
зафиксированных коммитах (см. `config.env`). Лицензии исходников — у апстрима
(virtio-win, QEMU, GPLv2/BSD). См. [`NOTICE`](NOTICE).
