# PostgreSQL 확장 설치 가이드 (macOS)

## 개요

Ruby-News 프로젝트는 한국어 전문 검색 및 벡터 검색을 위해 다음 PostgreSQL 확장이 필요합니다:

- **pg_search**(ParadeDB): 기사 검색용 BM25 인덱스. `shared_preload_libraries`에 `pg_search`를 넣고 재시작해야 한다. 아래 수동 설치 절차에는 없으므로 확장이 모두 든 `ra-pg` 이미지(PostgreSQL 18)를 쓰거나 [공식 설치 안내](https://www.paradedb.com/docs/operate/deploy/self-hosted/extension)를 따른다
- **pg_bigm**: 바이그램 기반 검색어 제안
- **textsearch_ko**: 검색에는 쓰지 않는다. 빈 DB에 과거 마이그레이션 전체를 돌릴 때만 필요하다 (mecab-ko 기반)
- **pgvector**: 벡터 임베딩 및 유사도 검색

## 빠른 시작: 현재 앱 (권장)

필요한 확장이 모두 든 `ra-pg` 이미지를 쓴다. `db/schema.rb`를 로드하므로 `textsearch_ko`를 활성화하지 않는다.

```bash
docker run -d --name ra-pg --platform linux/amd64 -p 5433:5432 \
  -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=postgres ghcr.io/stadia/ra-pg:18

# 기본 연결 포트는 5432이므로 컨테이너 주소를 지정한다. bin/dev와 bin/rails test도 이 값을 쓴다
export DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_development
export TEST_DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_test

# 개발 DB. 빈 DB면 schema.rb를 로드하고, 이미 있으면 남은 마이그레이션만 적용한다
bin/rails db:create db:migrate

# 테스트 DB. schema:load는 기존 테이블과 데이터를 지우므로 테스트 전용 DB에만 실행한다
RAILS_ENV=test bin/rails db:create:primary db:schema:load:primary
```

## 전체 마이그레이션 재생

빈 DB에 과거 마이그레이션을 처음부터 돌릴 때만 `textsearch_ko` 바이너리가 필요하다. 마이그레이션이 확장을 켰다가 `20261222000004`에서 제거하므로, 이미 마이그레이션한 DB에서 `CREATE EXTENSION textsearch_ko`를 직접 실행하지 않는다. `ra-pg` 이미지에는 바이너리가 들어 있다. 절차는 `AGENTS.md`의 `db/schema.rb` 항목을 따르되, 위 컨테이너를 쓰면 `TEST_DATABASE_URL`을 `postgres://postgres:postgres@localhost:5433/ra-news_schema_check`로 바꾼다.

아래는 이미지를 쓰지 않는 경우의 수동 설치 절차다. mecab-ko와 `textsearch_ko` 단계는 재생할 때만 필요하고, `pg_search`는 따로 설치해야 한다.

## 수동 설치 전제 조건

- macOS (Apple Silicon 또는 Intel)
- Homebrew 설치
- PostgreSQL 14 설치 (`brew install postgresql@14`)

## 수동 설치 요약

```bash
# 1. PostgreSQL 확장 디렉토리로 이동
cd /tmp

# Homebrew 경로 동적 설정 (Apple Silicon: /opt/homebrew, Intel: /usr/local)
BREW_PREFIX=$(brew --prefix)

# 2. pg_bigm 설치
git clone https://github.com/pgbigm/pg_bigm.git
cd pg_bigm
make USE_PGXS=1
sudo make install USE_PGXS=1
cd ..

# 3. mecab-ko 및 사전 설치 (전체 마이그레이션 재생용)
brew unlink mecab  # 기존 mecab이 있다면
brew install mecab-ko-dic
echo "dicdir = ${BREW_PREFIX}/lib/mecab/dic/mecab-ko-dic" | sudo tee "${BREW_PREFIX}/etc/mecabrc"

# 4. textsearch_ko 설치 (전체 마이그레이션 재생용, 패치 필요)
git clone https://github.com/i0seph/textsearch_ko.git
cd textsearch_ko

# 4-1. mecab 설정 경로 패치 적용
cat > patch.txt << EOF
--- ts_mecab_ko.c.orig	2025-11-19 16:00:00.000000000 +0900
+++ ts_mecab_ko.c	2025-11-19 16:00:00.000000000 +0900
@@ -145,8 +145,8 @@
 {
 	if (_mecab == NULL)
 	{
-		int			argc = 1;
-		char	   *argv[] = { "mecab" };
+		int			argc = 5;
+		char	   *argv[] = { "mecab", "-r", "${BREW_PREFIX}/etc/mecabrc", "-d", "${BREW_PREFIX}/lib/mecab/dic/mecab-ko-dic" };
 		_mecab = mecab_new(argc, argv);
 		mecab_assert(_mecab);
 	}
EOF

patch ts_mecab_ko.c < patch.txt

# 4-2. 빌드 및 설치
make USE_PGXS=1
sudo make install USE_PGXS=1

# 5. PostgreSQL 재시작
brew services restart postgresql@14

# 6. 마이그레이션 실행
cd /path/to/ruby-news
bin/rails db:migrate
```

## 상세 설치 과정

### 1. pg_bigm 설치

pg_bigm은 바이그램을 사용한 전문 검색 확장으로, 한국어를 포함한 다국어 검색에 유용합니다.

```bash
cd /tmp
git clone https://github.com/pgbigm/pg_bigm.git
cd pg_bigm
make USE_PGXS=1
sudo make install USE_PGXS=1
```

### 2. mecab-ko 및 사전 설치 (전체 마이그레이션 재생용)

textsearch_ko는 mecab-ko (한국어 형태소 분석기)를 사용합니다.

```bash
# Homebrew 경로 확인
BREW_PREFIX=$(brew --prefix)

# 기존 mecab과 충돌 방지
brew unlink mecab

# mecab-ko와 한국어 사전 설치
brew install mecab-ko-dic

# mecab 설정 파일 생성
echo "dicdir = ${BREW_PREFIX}/lib/mecab/dic/mecab-ko-dic" | sudo tee "${BREW_PREFIX}/etc/mecabrc"
```

**확인:**
```bash
mecab --version
# mecab of 0.996/ko-0.9.2

echo "테스트" | mecab
# 테스트	NNG,행위,F,테스트,*,*,*,*
# EOS
```

### 3. textsearch_ko 소스 빌드 및 패치 (전체 마이그레이션 재생용)

textsearch_ko는 PostgreSQL이 mecab 설정을 찾을 수 있도록 소스 코드 패치가 필요합니다.

> **참고: Docker vs macOS 환경 차이**
>
> 프로젝트의 `Dockerfile.postgres`에서는 `stadia/textsearch_ko` fork를 패치 없이 사용합니다.
> 이는 Linux 환경에서 mecab이 표준 경로(`/usr/local/etc/mecabrc`)에 설치되어
> textsearch_ko가 자동으로 설정을 찾을 수 있기 때문입니다.
>
> 반면 **macOS Homebrew 환경**에서는 mecab이 비표준 경로(`/opt/homebrew` 또는 `/usr/local`)에
> 설치되어 PostgreSQL 프로세스가 mecab 설정 파일을 찾지 못합니다.
> 따라서 macOS에서는 아래 패치가 필요합니다.
>
> 두 fork(`i0seph/textsearch_ko`, `stadia/textsearch_ko`) 모두 동일한 mecab 초기화 코드를
> 사용하므로 어느 쪽을 클론해도 macOS에서는 패치가 필요합니다.

```bash
cd /tmp
git clone https://github.com/i0seph/textsearch_ko.git
cd textsearch_ko
```

**패치 파일 생성 및 적용:**

`ts_mecab_ko.c` 파일의 `_PG_init` 함수에서 mecab 초기화 시 설정 파일 경로를 명시적으로 지정해야 합니다.

```bash
# Homebrew 경로 확인 (이전 단계에서 설정하지 않은 경우)
BREW_PREFIX=$(brew --prefix)

cat > patch.txt << EOF
--- ts_mecab_ko.c.orig	2025-11-19 16:00:00.000000000 +0900
+++ ts_mecab_ko.c	2025-11-19 16:00:00.000000000 +0900
@@ -145,8 +145,8 @@
 {
 	if (_mecab == NULL)
 	{
-		int			argc = 1;
-		char	   *argv[] = { "mecab" };
+		int			argc = 5;
+		char	   *argv[] = { "mecab", "-r", "${BREW_PREFIX}/etc/mecabrc", "-d", "${BREW_PREFIX}/lib/mecab/dic/mecab-ko-dic" };
 		_mecab = mecab_new(argc, argv);
 		mecab_assert(_mecab);
 	}
EOF

patch ts_mecab_ko.c < patch.txt
```

**빌드 및 설치:**

```bash
make USE_PGXS=1
sudo make install USE_PGXS=1
```

### 4. PostgreSQL 재시작

확장이 제대로 로드되도록 PostgreSQL을 재시작합니다.

```bash
brew services restart postgresql@14

# 재시작 확인
brew services list | grep postgresql@14
# postgresql@14 started
```

### 5. 마이그레이션 실행

```bash
cd /path/to/ruby-news
bin/rails db:migrate
```

## 트러블슈팅

### "mecab:" 오류

**증상:**
```
PG::ExternalRoutineException: ERROR:  mecab:
```

**원인:** PostgreSQL 프로세스가 mecab 설정 파일이나 사전을 찾지 못함

**해결방법:**
1. mecabrc 파일이 올바른 위치에 있는지 확인:
   ```bash
   cat "$(brew --prefix)/etc/mecabrc"
   # dicdir = /opt/homebrew/lib/mecab/dic/mecab-ko-dic (Apple Silicon)
   # dicdir = /usr/local/lib/mecab/dic/mecab-ko-dic (Intel)
   ```

2. 사전 파일이 존재하는지 확인:
   ```bash
   ls "$(brew --prefix)/lib/mecab/dic/mecab-ko-dic/"
   # char.bin  dicrc  left-id.def  matrix.bin  model.bin  pos-id.def  rewrite.def  ...
   ```

3. textsearch_ko 패치가 제대로 적용되었는지 확인:
   ```bash
   grep -A 3 'int.*argc.*=' /tmp/textsearch_ko/ts_mecab_ko.c | grep -A 2 '_PG_init' -A 10
   # argc = 5 와 mecabrc 경로가 포함되어 있어야 함
   ```

4. 패치를 다시 적용하고 재빌드:
   ```bash
   cd /tmp/textsearch_ko
   git checkout -- ts_mecab_ko.c  # 원본 파일 복원
   # 패치 재적용 (BREW_PREFIX 변수 설정 후)
   BREW_PREFIX=$(brew --prefix)
   # ... 패치 적용 (상세 설치 과정 섹션 참고)
   make USE_PGXS=1
   sudo make install USE_PGXS=1
   brew services restart postgresql@14
   ```

### "could not open extension control file" 오류

**증상:**
```
ERROR:  could not open extension control file "$(brew --prefix)/share/postgresql@14/extension/pg_bigm.control": No such file or directory
```

**원인:** 확장이 제대로 설치되지 않음

**해결방법:**
```bash
# 확장 파일 존재 확인
ls "$(brew --prefix)/share/postgresql@14/extension/pg_bigm.control"
ls "$(brew --prefix)/share/postgresql@14/extension/textsearch_ko.control"

# 없다면 해당 확장 재설치
cd /tmp/pg_bigm  # 또는 /tmp/textsearch_ko
sudo make install USE_PGXS=1
```

### mecab과 mecab-ko 충돌

**증상:**
```
Error: Cannot install mecab-ko because conflicting formulae are installed.
  mecab: because both install mecab binaries
```

**해결방법:**
```bash
brew unlink mecab
brew install mecab-ko-dic
```

### Intel Mac에서 경로 차이

Homebrew 경로는 아키텍처에 따라 다릅니다:
- Apple Silicon: `/opt/homebrew`
- Intel: `/usr/local`

이 문서의 모든 스크립트는 `$(brew --prefix)`를 사용하여 자동으로 올바른 경로를 감지합니다.
직접 경로를 확인하려면:
```bash
brew --prefix  # /opt/homebrew 또는 /usr/local 출력
```

### PostgreSQL 로그 확인

문제 발생 시 PostgreSQL 로그를 확인:
```bash
tail -f "$(brew --prefix)/var/log/postgresql@14.log"
```

## 다른 플랫폼

### Linux (Ubuntu/Debian)

Linux 환경에서는 mecab이 표준 경로에 설치되므로 **패치 없이** textsearch_ko를 설치할 수 있습니다.

```bash
# PostgreSQL 개발 패키지
sudo apt-get install postgresql-server-dev-14

# mecab 및 한국어 사전 설치
sudo apt-get install mecab libmecab-dev mecab-ko mecab-ko-dic
# 또는 소스에서 빌드 (https://bitbucket.org/eunjeon/mecab-ko)

# pg_bigm 설치
cd /tmp
git clone https://github.com/pgbigm/pg_bigm.git
cd pg_bigm
make USE_PGXS=1
sudo make install USE_PGXS=1

# textsearch_ko 설치 (패치 불필요)
cd /tmp
git clone https://github.com/stadia/textsearch_ko.git
cd textsearch_ko
make USE_PGXS=1
sudo make install USE_PGXS=1

# PostgreSQL 재시작
sudo systemctl restart postgresql
```

> **참고**: macOS와 달리 Linux에서는 mecab 설정 파일이 표준 경로(`/etc/mecabrc` 또는 `/usr/local/etc/mecabrc`)에
> 위치하므로 textsearch_ko가 자동으로 설정을 찾을 수 있습니다.

### Docker 환경

프로젝트에 `Dockerfile` 또는 `docker-compose.yml`이 있다면 확장 설치를 자동화할 수 있습니다:

```dockerfile
FROM postgres:14

# pg_bigm 설치
RUN apt-get update && apt-get install -y \
    build-essential \
    postgresql-server-dev-14 \
    git

RUN cd /tmp && \
    git clone https://github.com/pgbigm/pg_bigm.git && \
    cd pg_bigm && \
    make USE_PGXS=1 && \
    make install USE_PGXS=1

# mecab-ko 및 textsearch_ko 설치
# (추가 작업 필요)
```

## 검증

현재 앱에 필요한 확장이 설치되었는지 확인 (전체 마이그레이션을 재생하려면 `textsearch_ko`도 있어야 한다):

```bash
# Rails 콘솔에서
bin/rails runner "
  puts ActiveRecord::Base.connection.execute(\"
    SELECT * FROM pg_available_extensions 
    WHERE name IN ('pg_search', 'pg_bigm', 'vector')
  \").to_a
"
```

또는 psql에서:
```sql
\dx
-- 설치된 확장 목록 확인

SELECT * FROM pg_available_extensions 
WHERE name IN ('pg_search', 'pg_bigm', 'vector');
```

## 참고 자료

- [pg_bigm GitHub](https://github.com/pgbigm/pg_bigm)
- [textsearch_ko GitHub](https://github.com/i0seph/textsearch_ko)
- [mecab-ko-dic](https://github.com/bibreen/mecab-ko-dic)
- [pgvector](https://github.com/pgvector/pgvector)

## 기여

설치 과정에서 문제를 발견하거나 개선사항이 있다면 이슈나 PR을 환영합니다.
