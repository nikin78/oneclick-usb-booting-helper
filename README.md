# OneClick USB Booting Helper (`OneClick_USB_Boot.bat`)

[`asan-sid-change-auxiliary-tool`](https://github.com/nikin78/asan-sid-change-auxiliary-tool)에서 파생된 **USB 부팅 전용 경량 CLI 도구**입니다. 별도 설치 없이 단일 파일(`OneClick_USB_Boot.bat`) 실행 한 번으로 연결된 부팅 USB 상태를 판별해 즉시 재부팅합니다.

## 다운로드 및 실행

1. **[Releases](../../releases/latest)** 탭에서 최신 `OneClick_USB_Boot.bat` 파일을 내려받습니다.
2. 부팅할 USB를 연결한 뒤 `OneClick_USB_Boot.bat`을 **더블클릭**하거나 터미널에서 실행합니다. (관리자 권한 자동 요청)

**v1.1.0**부터 BCD 저장소를 사용할 수 없는 환경에서 확인된 GPT/FAT USB에 대해 UEFI `BootNext` 직접 등록을 시도합니다. 대상 파티션과 부팅 예약을 검증하고, 다른 부팅 예약이 확인되거나 변경 복구를 확인할 수 없으면 직접 부팅 경로에서 자동 재부팅을 중단합니다.

## 동작 방식

1. **부팅 가능한 USB 없음:** 경고 문구를 출력하고 종료합니다. (일반 데이터 전용 USB는 자동 제외)
2. **부팅 가능한 단일 USB 1개 연결:** 별도 안내나 입력 대기 없이 즉시 해당 USB로 1회성 직접 부팅합니다. (Windows 실행 중 연결한 USB 및 숨김 EFI 다중 파티션 USB 지원)
3. **부팅 USB 2개 이상 또는 멀티 부팅 USB 감지:** 진입 대상 및 조작 키 안내 출력 후 카운트다운(기본 7초) 뒤 **Windows 고급 부팅 메뉴(`장치 사용`)**로 진입합니다. (메인보드 자체 부트 메뉴는 UEFI 규격상 OS 직접 호출이 불가하여 고급 부팅을 사용하며, 고급 부팅 제한 환경에서는 **BIOS 셋업**으로 자동 대체됩니다.)
4. **직접 부팅이 어려운 환경 감지:** Legacy(MBR) 모드, BIOS 내 USB 부팅 차단·빠른 부팅(Fast Boot), 보안 부팅(Secure Boot) 서명 제한 등이 감지되면 조작 키 안내 출력 후 카운트다운(기본 7초) 뒤 **BIOS 셋업**으로 진입합니다.

> 카운트다운 중 `Enter`를 누르면 즉시 진입하며, `Esc`를 누르면 재부팅을 취소합니다.

## 선택 옵션 (CLI)

| 옵션 | 설명 |
| :--- | :--- |
| `--status` | 재부팅 없이 현재 PC·BIOS 상태, 인식된 USB, 적용 규칙(1~4) 확인 |
| `--dry-run` | NVRAM 변경 및 재부팅 없이 실행 예정 동작만 시뮬레이션 |
| `--delay <초>` | 고급 부팅·BIOS 진입 전 대기 시간 변경 (기본값 `7`, 범위 `0~60`) |
| `--help` | 간단한 도움말 출력 |

## 빌드 및 테스트

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Tool.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-Tool.ps1
```
