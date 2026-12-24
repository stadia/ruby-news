# PostgreSQL 확장 설치 가이드 (macOS)

## 개요

Ruby-News 프로젝트는 한국어 전문 검색 및 벡터 검색을 위해 다음 PostgreSQL 확장이 필요합니다:

- **pg_search**(ParadeDB): 기사 검색용 BM25 인덱스. `shared_preload_libraries`에 `pg_search`를 넣고 재시작해야 한다. 아래 수동 설치 절차에는 없으므로 확장이 모두 든 `ra-pg` 이미지(PostgreSQL 18)를 쓰거나 [공식 설치 안내](https://www.paradedb.com/docs/operate/deploy/self-hosted/extension)를 따른다
- **pg_bigm**: 바이그램 기반 검색어 제안
- **pgvector**: 벡터 임베딩 및 유사도 검색

## 빠른 시작: 현재 앱 (권장)

필요한 확장이 모두 든 `ra-pg` 이미지를 쓴다.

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

절차는 `AGENTS.md`의 `db/schema.rb` 항목을 따르되, 위 컨테이너를 쓰면 `TEST_DATABASE_URL`을 `postgres://postgres:postgres@localhost:5433/ra-news_schema_check`로 바꾼다.

아래는 이미지를 쓰지 않는 경우의 수동 설치 절차다. `pg_search`는 따로 설치해야 한다.

## 수동 설치 전제 조건

- macOS (Apple Silicon 또는 Intel)
- Homebrew 설치
- PostgreSQL 14 설치 (`brew install postgresql@14`)

## 수동 설치 요약

```bash
# 1. PostgreSQL 확장 디렉토리로 이동
cd /tmp

# 2. pg_bigm 설치
git clone https://github.com/pgbigm/pg_bigm.git
cd pg_bigm
make USE_PGXS=1
sudo make install USE_PGXS=1
cd ..

# 3. PostgreSQL 재시작
brew services restart postgresql@14

# 4. 마이그레이션 실행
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

### 2. PostgreSQL 재시작

확장이 제대로 로드되도록 PostgreSQL을 재시작합니다.

```bash
brew services restart postgresql@14

# 재시작 확인
brew services list | grep postgresql@14
# postgresql@14 started
```

### 3. 마이그레이션 실행

```bash
cd /path/to/ruby-news
bin/rails db:migrate
```

## 트러블슈팅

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

# 없다면 해당 확장 재설치
cd /tmp/pg_bigm
sudo make install USE_PGXS=1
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

```bash
# PostgreSQL 개발 패키지
sudo apt-get install postgresql-server-dev-14

# pg_bigm 설치
cd /tmp
git clone https://github.com/pgbigm/pg_bigm.git
cd pg_bigm
make USE_PGXS=1
sudo make install USE_PGXS=1

# PostgreSQL 재시작
sudo systemctl restart postgresql
```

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
```

## 검증

현재 앱에 필요한 확장이 설치되었는지 확인:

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
- [pgvector](https://github.com/pgvector/pgvector)

## 기여

설치 과정에서 문제를 발견하거나 개선사항이 있다면 이슈나 PR을 환영합니다.
