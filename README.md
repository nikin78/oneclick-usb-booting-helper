# OneClick USB Booting Helper

Windows에서 부팅 USB를 감지하고 다음 재부팅에 사용할 부팅 대상을 선택합니다.

[![최신 릴리스](https://img.shields.io/github/v/release/nikin78/oneclick-usb-booting-helper?label=release)](../../releases/latest)
[![MIT License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![Windows 10/11 · PowerShell 5.1](https://img.shields.io/badge/Windows%2010%2F11-PowerShell%205.1-0078D4)

## 빠른 사용법

1. 최신 `OneClick_USB_Boot.bat`을 내려받습니다. [Releases](../../releases/latest)
2. 부팅할 USB를 연결합니다.
3. 배치 파일을 더블클릭하고 관리자 권한을 승인합니다.

![예시 PC의 Ventoy USB 감지 결과](docs/images/cli_status_preview.svg)

```mermaid
flowchart LR
    A[USB 감지] --> B{유형 판별}
    B -->|부팅 USB 없음| C[안내 후 종료]
    B -->|단일 UEFI 부팅 대상| D[일회성 직접 부팅]
    B -->|다중 USB 또는 독립 부트로더| E[Windows 고급 부팅]
    B -->|Legacy 또는 펌웨어 제한| F[BIOS 셋업]
    E -->|고급 부팅 사용 불가| F
```

## 지원 부팅 디스크

| 유형 | 판별 및 동작 |
| --- | --- |
| Ventoy | MBR·GPT의 VTOYEFI로 직접 부팅. Secure Boot 환경에서는 서명된 shim, MOK 파일, 타사 UEFI CA 정책 확인 |
| WinPE | PhoenixPE, HBCD_PE, ESD-USB. FAT32·ESP 우선 |
| Rufus UEFI:NTFS | FAT shim과 NTFS·exFAT 페이로드. Secure Boot에서 shim과 드라이버 서명 확인 |
| Linux Live·GRUB | Secure Boot에서 서명된 shim 우선 |
| Windows To Go | Windows 부팅 관리자와 `winload.efi`가 있는 단일 OS 직접 부팅 |
| 멀티부팅 | 별도 OS 부트로더, rEFInd, Clover, OpenCore, YUMI 등 감지 시 고급 부팅 |
| Legacy MBR | UEFI 로더가 없으면 BIOS 셋업 안내 |

## CLI 옵션

| 옵션 | 동작 |
| --- | --- |
| `--status` | PC, BIOS, USB 유형 및 적용 규칙 표시 |
| `--json` | `--status` 또는 `--dry-run` 결과를 UTF-8 JSON으로 출력 |
| `--dry-run` | 예상 규칙과 경로 표시. 읽기 전용 |
| `--target-disk <번호>` | 해당 USB 디스크만 평가 |
| `--delay <초>` | 고급 부팅·BIOS 셋업 전 대기 시간 설정. 기본 `7`, 범위 `0~60` |
| `--no-pause` | 종료 대기 생략. 진단 모드에서 관리자 권한 자동 요청 생략 |
| `--help` | 옵션 도움말 표시 |

```cmd
OneClick_USB_Boot.bat --status --json --target-disk 2
```

## 요구 환경 및 무결성

Windows 10·11, 기본 Windows PowerShell 5.1. 전체 펌웨어 진단과 직접 부팅은 관리자 권한이 필요합니다.

```powershell
Get-FileHash .\OneClick_USB_Boot.bat -Algorithm SHA256
```

## 엔진 연동과 빌드

엔진 1.2.0(API 1.0)은 `engine-manifest.json`의 `modules`를 순서대로 dot-source하면 로드됩니다. [엔진 매니페스트](engine-manifest.json) · [asan-sid-change-auxiliary-tool](https://github.com/nikin78/asan-sid-change-auxiliary-tool)

진단은 `Get-UsbBootFullSnapshot $false`로 호출합니다. `Invoke-OneClickDirectUsbBoot`는 시스템 정보와 Rule 2 판정을 받아 일회성 부팅을 예약합니다. `-Reboot`를 지정하면 등록 검증 후 재부팅합니다.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Tool.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-Tool.ps1
```

## 주의사항

직접 부팅은 NVRAM에 일회성 부팅 대상을 예약한 뒤 재부팅합니다.
실행 전에 작업 중인 파일을 저장하세요.
소프트웨어는 보증 없이 있는 그대로 제공됩니다(AS-IS).

오류를 제보할 때는 민감 정보를 가린 `--status` 출력을 첨부해 주세요. [GitHub Issues](../../issues)

이 프로젝트는 MIT 라이선스로 배포합니다. [LICENSE](LICENSE)
