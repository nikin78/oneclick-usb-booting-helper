# AGENTS.md — OneClick USB Booting Helper

## 1. 언어 및 작업 원칙
- 모든 설명, 보고, 계획은 **한국어**로 작성한다.
- 사용자가 명시적으로 요청한 범위 외의 정상 동작 코드는 임의로 리팩토링하거나 삭제하지 않는다.
- 수정 전 반드시 대상 모듈과 영향 범위를 먼저 분석·보고하고 승인 후 패치한다.

## 2. 실행 환경 및 호환성 제약
- **대상 환경:** 서울아산병원 오프라인·망분리 Windows 10 / Windows 11 PC (골든 이미지 복제 환경 포함 — WMI 손상 가능성 항상 고려)
- **런타임:** 외부 런타임·모듈 설치 없는 기본 **Batch + PowerShell 5.1** 호환 유지
- **단일 배포 파일:** 소스 수정은 반드시 `modules/*`에서 진행하고, `OneClick_USB_Boot.bat`은 `tools/Build-Tool.ps1`로 재생성한다.

## 3. 포맷·인코딩·정적 분석 규칙
- `.editorconfig` 및 `.vscode/settings.json` 준수: 줄바꿈 `CRLF`, 모듈 내 1-space 들여쓰기 보존, 순수 ASCII 요구 파일(`.bat`, `tools/Test-Tool.ps1`) 인코딩 깨짐 금지.
- 기존 PnP·디스크·UEFI 다중 파티션(숨김 FAT32/ESP 우선, VMD/VHDX 오분류 차단) 및 병원 기종별 BIOS 오탐 방지 로직을 훼손하지 않는다.

## 4. 안전 및 필수 검증 절차
- 개발 PC에서 실제 재부팅, NVRAM 수정, 디스크 파티션 변경 명령을 직접 실행하지 않는다 (`--status`, `--dry-run` 및 단위 테스트만 실행).
- 코드 수정 후 반드시 아래 3가지를 통과해야 완료로 간주한다:
  1. `powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Tool.ps1`
  2. `powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-Tool.ps1`
  3. `PSScriptAnalyzerSettings.psd1` 기준 정적 분석 경고 0건 유지