# AGENTS.md — OneClick USB Booting Helper

## 1. 언어 및 작업 원칙

- 모든 설명, 보고, 계획은 **한국어**로 작성한다.
- 사용자가 명시적으로 요청한 범위 외의 정상 동작 코드는 임의로 리팩토링하거나 삭제하지 않는다.
- 수정 전 대상 모듈과 영향 범위를 분석·보고한다. 사용자가 수정 범위와 자율 진행을 승인한 작업은 범위 내에서 진행한다.

## 2. 실행 환경 및 구조

- 대상은 서울아산병원 오프라인·망분리 Windows 10 / Windows 11 PC다. 골든 이미지 복제 환경의 WMI 손상 가능성을 고려한다.
- 제품 코드는 C# **.NET Framework 4.8**이며, 빌드와 테스트 스크립트는 Windows PowerShell 5.1을 지원한다.
- `src/OneClickUsbBoot.Core`에서 부팅 엔진을 관리하고 `src/OneClickUsbBoot.App`에서 CLI를 관리한다. `engine-manifest.json`의 `coreFiles`는 실제 Core 프로젝트와 동기화한다.
- `tools/Build-Tool.ps1`로 Core 소스를 포함한 `dist/OneClick_USB_Boot_v{VERSION}.exe`와 `dist/SHA256SUMS.txt`를 생성한다. 실행에 필요한 외부 DLL은 0개다.

## 3. 포맷·인코딩·호환성

- `.editorconfig`와 `.vscode/settings.json`에 따라 CRLF 줄바꿈을 사용하고 `tools/Test-Tool.ps1`은 ASCII로 유지한다.
- PnP·디스크 분류, 숨김 FAT32/ESP 우선 처리, VMD/VHDX 오분류 방지 및 병원 기종별 BIOS 판별을 유지한다.

## 4. 검증·배포·민감정보 감사

- 개발 PC에서는 실제 재부팅, NVRAM·BCD 수정, `C:\_OneClickPE_Tmp` 쓰기, 디스크 파티션 변경을 실행하지 않는다. `--status`, `--dry-run`, `--json`, `--help`와 Mock 테스트로 검증한다.
- Release 빌드에서 컴파일러 경고 0건을 확인한다. 전체 C# 단위 테스트와 CLI·JSON 테스트, PE 헤더 검사, 기동 시간 측정, 한글 이름의 읽기 전용 실행 파일 스모크(실행 폴더 쓰기 0바이트)를 통과한다.
- `Invoke-ScriptAnalyzer -Path .\tools -Settings .\PSScriptAnalyzerSettings.psd1 -Severity Error,Warning` 결과 Error/Warning 0건을 확인한다.
- 공개 저장소의 현재 `HEAD` 추적 파일, 이번 릴리스 변경분, `README.md`, `docs/images/*`, 새 릴리스 노트에서 실제 직원 실명, 실제 사내 IP, 실제 Machine SID, 외부 API 토큰이 **0건**인지 감사한다. 감사 중 만든 임시 스크립트는 사용 직후 삭제한다.
- `v2.0.0` 이전의 `v1.*` 커밋·태그 이력에만 잔존하는 내용은 푸시 또는 릴리스 보류 사유에서 제외한다. 구 PowerShell 배포판은 `v1.2.0`에 보존한다.
- `VERSION`, 앱 프로젝트, 어셈블리와 엔진 매니페스트의 버전을 동기화한다. `dist/`, `bin/`, `obj/`는 스테이징에서 제외하고 강제 푸시를 금지한다. 검증된 EXE와 체크섬을 정식 GitHub Release에 첨부한다.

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