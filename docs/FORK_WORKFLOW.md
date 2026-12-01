# 포크 작업 흐름

| 브랜치           | 용도                                                             |
| ---------------- | ---------------------------------------------------------------- |
| `main`           | `upstream/main`을 fast-forward로 따라간다. 직접 커밋하지 않는다. |
| `custom`         | 개인 기능과 업스트림 변경을 통합한다. 이 포크의 기본 브랜치다.   |
| `feature/<name>` | `custom`에서 기능별로 분기하고 `custom`을 대상으로 PR을 연다.    |

Git은 `custom`과 `custom/<name>`을 동시에 브랜치로 저장할 수 없다. 개인 기능은 `packages/custom-*`나 `apps/*/src/custom/`에 둔다. 업스트림 코드에 연결이 필요하면 등록용 import나 훅 한 줄만 추가한다.

```bash
git switch custom
git pull --ff-only origin custom
git switch -c feature/my-feature
```

## 업스트림 동기화

```bash
./scripts/fork-sync.sh --dry-run
./scripts/fork-sync.sh --strategy merge
./scripts/fork-sync.sh --strategy merge --ref upstream/some-branch --no-push
./scripts/fork-sync.sh --ref refs/tags/v0.1.13 --no-push
./scripts/fork-sync.sh --latest-release --verify
./scripts/fork-sync.sh --strategy rebase --no-push
```

기본 전략은 `merge`다. 스크립트는 업스트림과 태그를 가져와 `main`을 fast-forward한 뒤 `origin/main`에 푸시하고, `custom`에 선택한 ref를 통합한다. `--no-push`는 원격 쓰기를 생략한다. 최신 릴리스 선택은 업스트림의 안정 버전 `vMAJOR.MINOR.PATCH` 태그를 버전 순서로 비교한다. `--verify`는 고정된 의존성을 설치하고 타입을 검사한다.

공유한 `custom`에는 기본 병합을 쓴다. 리베이스는 아직 푸시하지 않은 로컬 커밋에 쓴다. 결과를 확인한 뒤 `git push origin custom`으로 게시한다.

## 충돌과 복구

충돌이 나면 출력에 파일 목록과 UTC 시각으로 만든 로컬 백업 태그가 나온다. 파일을 해결한 뒤 `git add`로 표시하고 `git merge --continue` 또는 `git rebase --continue`를 실행한다.

취소하려면 진행 중인 작업에 맞는 명령을 실행한다.

```bash
git merge --abort
# 리베이스 중이라면 git rebase --abort
```

이후 작업을 보존해야 하면 먼저 커밋하거나 stash한다. 로컬 `custom`을 특정 백업 태그로 되돌릴 때는 아래 예시의 시각을 출력에 나온 값으로 바꾼다. 이미 공유한 변경은 되돌림 커밋으로 복구한다.

```bash
git switch custom
git tag --list 'fork-backup/*' --sort=-refname
git reset --hard fork-backup/20261202-030000
```

## GitHub Actions

`Sync upstream`은 매주 월요일 03:00 UTC에 실행된다. 수동 실행에서 업스트림 브랜치 이름이나 `refs/tags/<tag>`를 입력한다. `use_latest_release`를 켜면 최신 안정 릴리스를 선택한다. 워크플로는 `main`을 미러링하고, 통합할 변경이 있으면 `sync/upstream-*`에서 `custom`으로 PR을 열거나 기존 PR을 갱신한다. 충돌이 나면 파일 목록과 해결 명령을 이슈에 남긴다.

예약 실행과 수동 실행을 위해 기본 브랜치를 `custom`으로 둔다. 포크에서 Issues와 Actions를 켜고, Workflow permissions의 **Allow GitHub Actions to create and approve pull requests**를 활성화한다.

## 로컬 실행과 빌드

`package.json`이 지정한 Node와 pnpm을 사용한다. 전역 pnpm 버전이 다르면 스크립트가 Corepack으로 고정 버전을 실행한다. 의존성 설치는 잠금 파일과 `pnpm-workspace.yaml`의 빌드 스크립트 허용 목록을 사용한다.

```bash
./scripts/fork-build-local.sh                 # 전체 워크스페이스 빌드
./scripts/fork-build-local.sh --target dev    # 서버와 웹 개발 모드
./scripts/fork-build-local.sh --target desktop
./scripts/fork-build-local.sh --target dmg    # macOS arm64, release/에 저장
```

개발 데이터는 체크아웃의 `.t3/fork-dev`에 저장한다. DMG는 로컬 산출물이다. 스크립트는 `/Applications/T3 Code (Beta).app`을 설치 또는 재시작하지 않으며 `~/.t3`에 데이터를 쓰지 않는다.
