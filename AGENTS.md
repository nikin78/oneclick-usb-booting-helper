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

## 5. 대상 PC 기종 · BIOS 매트릭스 (원본 자산 DB 요약 — 절대 이 범위 밖 임의 추측 금지)
- **규모/OS:** 기존 대상 9,803대(Win10 7,453 / Win11 1,685 / Win7·XP·Server 극소수) + 신규 교체분 `C26...D8` 4,435대(Win11)
- **HP (7,417대+):**
  - `H8` (3,349대, 2017~19): ProDesk 600 G3 TWR/MT(i5-7500/6500) + **일부 G2 TWR(272대) 혼재**
  - `H2` (1,239대, 2023~25): 2023년형(606대, Win10/11) + 2024~25년형(633대, i5-13500, Win11, Elite Tower 800 G9 계열)
  - `H6` (1,072대, 2016~17): ProDesk 600 G2 TWR(i5-6500) — Legacy Support ON 시 회색 비활성 Secure Boot 잔존 오탐 주의
  - `H1` (590대, 2022~23): i5-11500, NVMe+HDD, Win10/11
  - `H4` (351대) / `HS` (96대, 2014~16): ProDesk 600 G1 TWR(i5-4590/4570) — Legacy/Secure Boot 오탐 주의
  - `H3` (70대): **연도·CPU 교차 판별 필수** — 2013~14 구형(60대, i5-3470/i7-3770, Compaq Pro 6300) vs 2024 재사용 신형(10대, i5-13500, Win11, Elite Tower 800 G9)
  - `H0` (12대, i7-6700K) / `H7` (6대, 혼합) / `HD` (12대, ProDesk 600 G2 DM): 혼합·재등록 코드 — 타 제조사 보드를 HP로 오분류 차단 필수
- **Samsung (2,019대):**
  - `S8` (1,268대, 2019, i5-8500) / `S9` (619대, 2019~20, i5-8500/9500): SATA SSD, Win10/11 — Fast BIOS Mode 주의
  - `S5` (108대, 2011~12, i5-2300) / `S4` (24대, 2010~11, **실제 i5-650**, 현황표 `i5-6500` 오타 주의): 구형 Legacy(MBR) 가능성 높음
- **Dell (기존 1,005대 + 신규 4,435대):**
  - `D1` (1,005대, 2020~21, i5-9500, NVMe) / `D8` (신규 4,435대, Win11): Intel VMD(`RAID On`) 내장 디스크 오분류 방지, 숨김 FAT32/ESP 최우선(NTFS 직접 부팅 미지원 보드 대응), `UefiBootPathSecurity`·`Microsoft UEFI CA` 주의