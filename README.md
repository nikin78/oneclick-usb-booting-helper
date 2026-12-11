# OneClick USB Booting Helper

Windows에서 부팅 USB를 감지해 다음 재부팅에 사용할 대상을 선택합니다. Windows 10·11의 .NET Framework 4.8에서 단일 실행 파일로 동작합니다.

## 사용법

1. `OneClick_USB_Boot_v2.0.0.exe`와 `SHA256SUMS.txt`를 내려받습니다. [최신 릴리스](../../releases/latest)
2. 부팅 USB를 연결하고 작업 중인 파일을 저장합니다.
3. 실행 파일을 더블클릭하고 관리자 권한을 승인합니다.

| 규칙 | 동작 |
| --- | --- |
| Rule 1 | 부팅 가능한 USB가 없으면 안내하고 종료 |
| Rule 2 | 단일 USB의 일회성 부팅을 검증한 뒤 즉시 재부팅 |
| Rule 3 | 여러 부팅 USB 또는 독립 부트로더를 감지하면 Windows 고급 부팅 메뉴로 진입 |
| Rule 4 | 펌웨어 제한이 있으면 표준 WinPE RAMDISK를 시도하고, 적용할 수 없으면 BIOS 설정으로 진입 |

**Ventoy**는 MBR·GPT의 숨김 VTOYEFI 파티션을 Raw FAT으로 읽고 직접 부팅합니다. Secure Boot 환경에서는 서명된 shim과 타사 UEFI CA 정책을 확인합니다.

**표준 WinPE USB**의 `boot.wim`은 직접 부팅이 실패하거나 펌웨어 제한이 있을 때 시스템 드라이브의 RAMDISK 부팅에 사용할 수 있습니다. 일반 Windows에서 다시 실행하면 남은 RAMDISK BCD 항목과 임시 폴더를 정리합니다. Ventoy, 멀티부팅, Windows 설치 미디어는 RAMDISK 대상에서 제외합니다.

![예시 PC에서 실행한 Ventoy 상태 진단](docs/images/cli_status_preview.svg)

## CLI 옵션

```powershell
.\OneClick_USB_Boot_v2.0.0.exe --status --json --no-pause
.\OneClick_USB_Boot_v2.0.0.exe --dry-run --target-disk 2 --no-pause
Get-FileHash .\OneClick_USB_Boot_v2.0.0.exe -Algorithm SHA256
```

| 옵션 | 동작 |
| --- | --- |
| 인자 없음 | Rule 1~4 자동 실행 |
| `--status` | 시스템, BIOS, USB와 부팅 판정 표시 |
| `--dry-run` | 상태를 변경하지 않고 예정된 부팅 경로 표시 |
| `--json` | `--status` 또는 `--dry-run`을 UTF-8 JSON으로 출력 |
| `--target-disk N` | 지정한 USB 디스크만 평가 |
| `--delay N` | 메뉴 진입 또는 Rule 4 RAMDISK 전 0~60초 대기. 기본 7초, Enter 즉시 실행, Esc 취소 |
| `--no-pause` | 종료 대기 생략 및 진단 시 관리자 권한 자동 요청 생략 |
| `--ramdisk` / `--no-ramdisk` | 표준 WinPE RAMDISK 우선 사용 / 자동 폴백 끄기 |
| `--cleanup-ramdisk` | 남아 있는 RAMDISK BCD 항목과 임시 파일 정리 |
| `--help` / `--version` | 도움말 / 버전 표시 |

관리자 권한으로 실행한 터미널에서는 숨김 USB 파티션과 펌웨어 항목까지 진단할 수 있습니다. 제보에 진단 출력을 첨부할 때는 PC 이름과 장치 식별 정보를 가려 주세요. [GitHub Issues](../../issues)

## 엔진 연동 및 빌드

.NET Framework 4.8용 Core 2.0.0(API 2.0)의 소스는 `src/OneClickUsbBoot.Core`에 있습니다. `engine-manifest.json`의 `coreFiles`는 저장소 루트 기준 경로입니다. 읽기 전용 진단은 `OneClickBootFacade.CaptureSnapshot`에 `StatusOnly` 또는 `DryRun`을 지정합니다. [엔진 매니페스트](engine-manifest.json)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Tool.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-Tool.ps1
Invoke-ScriptAnalyzer -Path .\tools -Settings .\PSScriptAnalyzerSettings.psd1 -Severity Error,Warning
```

[MIT 라이선스](LICENSE)
