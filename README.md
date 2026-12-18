# postgres

An **asynchronous** PostgreSQL client for cp3 built on libpq (tested against
libpq 17.6 headers; runtime DLLs vendored from PostgreSQL 17.x).

- All I/O is driven by cp3's async runtime — nothing blocks the event loop.
- libpq is wrapped behind integer handles so the API is usable across cp3
  module boundaries on Windows x64.
- Parameters are packed as space-separated wire strings; results are read
  through free functions.
- Server-side prepared statements, binary result formats, query cancellation
  (`pg_cancel_backend` / `PQcancel`), and a connection pool.

Version 0.4.0 targets **CP3 0.4.1 on Windows x64**. Download
[`postgres.cp3pak`](https://github.com/Krishnesh-Mishra/postgres-cp3/releases/download/v0.4.0/postgres.cp3pak)
and run `cp3 install postgres.cp3pak` from your application directory.

## Quick start

```cp3
import console from "std/console";
import { env } from "std/env";
import {
  connect, queryParams, close, valueByName, clear, textParam,
} from "postgres";

const conn = await connect(env.get("CP3_PG_CONNINFO", { default: "" }));
if (conn > 0) {
  const res = await queryParams(conn, "select $1::text as greeting",
                                textParam("hello"));
  console.log("greeting:", valueByName(res, 0, "greeting"));
  clear(res);
  close(conn);
}
```

A complete example (mirrors `benchmark/cp3/bench.cp3`):

```cp3
import console from "std/console";
import {
  connect, close, queryParams, clear, valueByName,
  textParam, poolCreate, poolQuery, poolEnd,
} from "postgres";

const conn = await connect("host=127.0.0.1 port=55432 dbname=cp3_test user=postgres");
if (conn === 0) {
  throw new Error("could not connect");
}

const res = await queryParams(conn, "select $1::text as greeting", textParam("hello"));
console.log("greeting:", valueByName(res, 0, "greeting"));
clear(res);
close(conn);

// Pool of up to 16 connections:
const pool = poolCreate("host=127.0.0.1 port=55432 dbname=cp3_test user=postgres", 16, 0);
const pres = await poolQuery(pool, "select 1 as one");
clear(pres);
await poolEnd(pool);
```

## Build the package

```bash
# Type-check and pack the package (writes .cp3/out/postgres.cp3pak)
cp3 check src/index.cp3
cp3 build
```

The pack depends on the native tree, which is prebuilt in `native/`. If you
edit the shim (`native/include/postgres_shim.h` / `native/src/*.cpp`),
rebuild the static library first:

```bash
pwsh -File native/build.ps1 -Regenerate
```

This also re-runs `cp3 native-install` and rewrites the generated binding
metadata to repository-relative paths. `-RebuildImportLib` rebuilds
`native/lib/libpq.a` from `native/runtime/libpq.dll` via MinGW gendef/dlltool.

## Run the test suite

The suite needs a running PostgreSQL server. The helper starts a throwaway
cluster in `%TEMP%` unless one is already listening (it tries
`initdb`/`pg_ctl` from a PostgreSQL 17 binary directory you pass with
`-PgBin` or that it finds on PATH):

```bash
pwsh -File tests/run.ps1                      # throwaway cluster, dropped at the end
pwsh -File tests/run.ps1 -NoStart -Port 5432  # reuse a running server
```

Or with Docker (this is how the current results were produced — expects no
other containers; `postgres:17` from Docker Hub):

```bash
docker run -d --name postgres-test-server \
  -p 127.0.0.1:55432:5432 \
  -e POSTGRES_HOST_AUTH_METHOD=trust \
  -e POSTGRES_DB=cp3_test \
  postgres:17

pwsh -File tests/run.ps1 -NoStart -Port 55432 -User postgres
# or directly: python benchmark/run.py  (uses 127.0.0.1:55432 cp3_test)
docker stop postgres-test-server && docker rm postgres-test-server
```

Configuration: `CP3_PG_HOST`, `CP3_PG_PORT`, `CP3_PG_DB`, `CP3_PG_USER`,
`CP3_PG_PASSWORD`, or a full libpq conninfo in `CP3_PG_CONNINFO` (wins).

The suite is a pipeline of stages (`tests/src/stages/*.cp3`) behind
`tests/src/main.cp3`. Stages that need a live server open their own
connections; a failing stage logs `not ok - ...` and the pipeline continues.
Without a server the suite fails fast with `could not connect` instead of
hanging (the default `connect_timeout` is 2 s in the test config).

## Public API

Connection and result handles use `i64`. Pool IDs, ports, timeouts in
milliseconds, row and column indexes, counts and status codes use `i32`.
Use `intParam` for `i64`, `realParam` for `f64` and `boolParam` for `bool`.
For an existing `i32` variable, call `intParam(parseTo<i64>(value))`.
Server calls are asynchronous. Result accessors are synchronous.

### Connections

| Function | Description |
|---|---|
| `connect(conninfo: string): Promise<i64>` | Open a connection; handle > 0, or 0 on failure |
| `connectTo(host, port, database, user, password): Promise<i64>` | Same, from fields |
| `conninfo(host, port, database, user, password): string` | Quoted libpq conninfo |
| `conninfoString(host, port, database, user, password): string` | Alias for `conninfo` |
| `quoteConninfoField(value: string): string` | libpq-quoted conninfo field |
| `close(conn: i64): undefined` | Close a connection (0 / unknown is a no-op) |
| `status(conn: i64): i32` | `ConnStatusType`; -1 for unknown handle |
| `isOpen(conn: i64): bool` | Live and connected |
| `connectionError(conn: i64): string` | Last libpq error for the connection |
| `lastError(): string` | Last `connect()` failure on this thread |
| `serverVersion(conn: i64): i32` | Version like 170006; -1 for unknown |
| `escapeLiteral(conn, value): string` | `PQescapeLiteral` |
| `escapeIdentifier(conn, value): string` | `PQescapeIdentifier` |

### Queries

| Function | Description |
|---|---|
| `query(conn, sql): Promise<i64>` | Simple protocol; result handle or 0 |
| `queryTimeout(conn, sql, ms): Promise<i64>` | Same, with a client-side `statement_timeout` (PQcancel watchdog) |
| `queryParams(conn, sql, packed): Promise<i64>` | Extended protocol; `packed` from param factories |
| `queryParamsBinary(conn, sql, packed): Promise<i64>` | Extended protocol, binary result format |
| `queryParamsTimeout(conn, sql, packed, ms): Promise<i64>` | queryParams with a client-side `statement_timeout` |
| `prepare(conn, name, sql, nparams): Promise<bool>` | Create a named server-side prepared statement |
| `executePrepared(conn, name, packed): Promise<i64>` | Execute it |
| `executePreparedBinary(conn, name, packed): Promise<i64>` | Execute with binary format |
| `execute(conn, sql): Promise<i32>` | DDL/DML; affected rows or -1 on failure |
| `executeParams(conn, sql, packed): Promise<i32>` | Same with parameters |
| `transaction(conn, fn): Promise<undefined>` | `BEGIN` / `COMMIT` (or `ROLLBACK` on throw) around `fn(conn)` |

Parameters are `string`s produced by the factories in `params.cp3` and joined
with single spaces:

```cp3
import { textParam, intParam, boolParam, nilParam, pack2 } from "postgres";

textParam("a string");           // any value, UTF-8, may contain spaces/NULs
intParam(42);                     // signed 64-bit integer
boolParam(true);                  // "true" / "false"
nilParam();                       // SQL NULL
pack2(textParam("a"), intParam(7)); // "$1 $2" wire segments
```

### Result inspection (synchronous)

| Function | Description |
|---|---|
| `resultStatus(res): i32` | `ExecStatusType`; -1 for unknown |
| `resultError(res): string` | Error text (`""` on success) |
| `resultOk(res): bool` | Live and error-free |
| `resultDiag(res, field: i32): string` | `PQresultErrorField` by single-char code (67=`'C'` sqlstate, 83=`'S'` severity, 77=`'M'` message, 80=`'P'` position) |
| `resultSqlstate(res): string` | SQLSTATE or `""` |
| `resultSeverity(res): string` | Severity or `""` |
| `command(res): string` | Command tag, e.g. `"INSERT 0 1"` |
| `affected(res): i32` | Rows changed by INSERT/UPDATE/DELETE; -1 unknown |
| `rowCount(res): i32` | Rows returned; -1 unknown |
| `fieldCount(res): i32` | Columns; -1 unknown |
| `columnName(res, col): string` / `columnIndex(res, name): i32` / `fieldOid(res, col): i32` | Column metadata |
| `value(res, row, col): string` / `valueByName(res, row, name): string` | Cell text (`""` for NULL) |
| `valueBinary(res, row, col): string` / `valueBinaryByName(res, row, name): string` | OID-decoded binary cell |
| `isNull(res, row, col): bool` / `isNullByName(res, row, name): bool` | NULL test |
| `clear(res: i64): undefined` | Release a result handle |

Constants: `CONNECTION_OK`, `CONNECTION_BAD`, `RESULT_EMPTY_QUERY`,
`RESULT_COMMAND_OK`, `RESULT_TUPLES_OK`, `RESULT_FATAL_ERROR`,
`RESULT_PIPELINE_SYNC`, `RESULT_PIPELINE_ABORTED`.

### Connection pool

A single legacy pool per module instance. In a CP3 worker program each
worker has its own module state and legacy pool. `poolCreate` always returns `1`.

| Function | Description |
|---|---|
| `poolCreate(conninfo, max, connectionTimeoutMillis): i32` | `max` live connections (0 → 10); `connectionTimeoutMillis` for waiting acquisitions (0 → wait forever) |
| `poolSize(poolId)` / `poolPending(poolId)` | Live / checked-out connection counts |
| `poolQuery(poolId, sql): Promise<i64>` | Simple query on the next available client |
| `poolQueryParams(poolId, sql, packed): Promise<i64>` | Extended protocol |
| `poolQueryParamsBinary(poolId, sql, packed): Promise<i64>` | Binary format |
| `poolExecute(poolId, sql)` / `poolExecuteParams(poolId, sql, packed)` | DDL/DML; affected rows |
| `poolAcquire(poolId)` / `poolRelease(poolId, handle)` | Explicit checkout/checkin for custom use |
| `poolEnd(poolId): Promise<undefined>` | Close idle connections, wait for in-flight work |

All `poolQuery*` calls serialize per-connection internally; waiting
acquisitions are parked FIFO and hand out connections in order. Cancellation
of a running statement uses `PQcancel` on a dedicated connection — either
out-of-band (another connection calls `pg_cancel_backend`, see the
cancellation stage of the test suite) or client-side via
`queryTimeout`/`queryParamsTimeout`.

### createClient wrapper

`createClient` returns a worker-local `PostgresClient` facade over the
pool. It is additive: every free function above keeps its exact behavior
when the wrapper is not used.

```cp3
import { createClientWithOptions, PostgresConnectionOptions,
         CreateClientOptions, clear, valueByName } from "postgres";

const connection = new PostgresConnectionOptions();
connection.host = "127.0.0.1";
connection.port = 55432;        // 0 folds to 5432 (see keys below)
connection.database = "cp3_test"; // dbname is an accepted alias
connection.user = "postgres";
// connection.password / hostaddr / sslmode / service stay "" unless set

const options = new CreateClientOptions();
options.shared = true;          // optional, default false
options.poolSize = 4;           // optional, 0 -> 10

const client = await createClientWithOptions(connection, options);
const res = await client.query("select 1 as one");
console.log("one:", valueByName(res, 0, "one"));
clear(res);
await client.close();
```

| Entry point | Description |
|---|---|
| `createClient(conninfoString, options?): Promise<PostgresClient>` | Raw libpq conninfo string form |
| `createClientWithOptions(connectionOptions, options?): Promise<PostgresClient>` | Structured-fields form (primary sharing path) |
| `PostgresConnectionOptions` | `host`, `port`, `database`/`dbname`, `user`, `password`, `hostaddr`, `sslmode`, `service` (all default `""`/`0`) |
| `CreateClientOptions` | `shared: bool = false`, `poolSize: i32 = 0`, `timeout: i32 = 0` (pool acquisition timeout ms) |
| `client.query(sql)` / `client.queryParams(sql, packed)` / `client.queryParamsBinary(sql, packed)` | Delegates to `poolQuery`/`poolQueryParams`/`poolQueryParamsBinary`; result handles follow `clear()` ownership |
| `client.execute(sql)` / `client.executeParams(sql, packed)` | Delegates to `poolExecute`/`poolExecuteParams` |
| `client.close(): Promise<undefined>` | Idempotent release (see below) |
| `client.isClosed()` / `client.poolId` / `client.shared` | State inspection. For a shared client, `poolId` is 0 because there is no legacy pool handle. |

Two entry points instead of one `string | options` parameter because
cp3 0.4.0 cannot discriminate such a union (`typeof` narrowing is
CP3401, `instanceof` is CP3406); for the same codegen reasons options
are concrete classes (`new CreateClientOptions()`, set fields) rather
than all-optional interfaces, and the parameterized query is the
explicit `queryParams` method rather than an optional method parameter.

Ownership and release:

- `close()` releases the facade exactly once; later `close()` calls are
  no-ops. Any query/execute on a released client throws a clear
  `released` error.
- Non-shared (default): `close()` calls `poolEnd()`. Because the native
  legacy pool is still a singleton per module instance (see above), that ends the
  one underlying pool for every non-shared wrapper on that module instance —
  the same semantics existing `poolCreate` callers already have.
- Creation probes the pool with a real query, so `createClient` rejects
  (after cleaning up the half-created pool) when the server is
  unreachable, instead of handing out a dead client.

Sharing (`shared: true`, v1 semantics — one shared pool per process):

- The runtime creates one owner-thread resource for this package. Its
  factory creates a private pool and probes its connection. Creation fails
  if the server is unavailable; the next attempt retries.
- The owner checks the canonical conninfo key on every acquisition.
  A different key while the pool is alive is rejected, preventing
  a caller from changing another caller's database connection settings.
- Each client forwards queries to the owner's pool. Closing one client
  releases its own handle. The owner finalizer ends the pool after the
  last handle and all forwarding operations finish. A new acquisition
  can create a new pool. The legacy free-call pool has its own state.
- `poolSize` and `timeout` are excluded from the key: the first shared
  creator's values win and later differing values are ignored.
- Key composition: the structured form canonicalizes to
  `postgres:structured:` + a conninfo string built with `conninfo()`'s
  quoting and field order (`host`, `port`, `dbname`, `user`,
  `password`), with `port 0 -> 5432`, `database` falling back to
  `dbname`, absent fields folded as quoted empty strings, and non-empty
  `hostaddr`/`sslmode`/`service` appended in that order. Empty
  host/user/database fold verbatim (`""`), not to libpq's
  environment-dependent defaults, so pass fields explicitly when
  sharing between callers that might omit them. The raw string form
  keys as `postgres:raw:` + the exact string: ordering/spacing variants
  of the same target are different keys and are rejected while a differently
  keyed shared pool is alive (prefer the structured form for sharing).
  Keys embed the password
  (auth identity): never log conninfos or keys; wrapper errors exclude
  them. `canonicalPoolKey()` / `canonicalPoolKeyForConninfo()` /
  `buildConninfoString()` are exported for tests and diagnostics.

> Shared clients use the SharedResource runtime in CP3 0.4.1.

## Benchmarks

`benchmark/` has the same five workloads against libpq (C), this package
(cp3) and node-postgres (`pg`). See [benchmark/README.md](benchmark/README.md).

```powershell
python benchmark/run.py                          # against a running server
python benchmark/run.py --start-pg --pg-bin "<pg 17 bin>"   # throwaway cluster
```

## Design notes

- **Pointer-free boundary.** libpq's `PGconn*`/`PGresult*` live on the C++
  side of the shim as `long long` handles; cp3 never sees them.
- **Ownership.** `connect()`/`query()` return handles; `close()`/`clear()`
  release them. Unknown handles return documented sentinels (`-1`, `""`,
  `false`) instead of crashing. Results and connections are independent.
- **Async.** Everything that waits on the server is `async`; the polling
  wait is timer-driven (5 ms) on top of libpq's non-blocking API.
- **Statement timeouts.** `queryTimeout`/`queryParamsTimeout` cancel the
  statement from a dedicated connection (PQcancel) when it overruns; the
  cancelled statement reports its own error result with SQLSTATE 57014.
- **Wire-format parameters.** `v:<base64-of-bytes>` or `n` for NULL,
  space-separated, with explicit length — arbitrary bytes round-trip.
- **Binary results.** `queryParamsBinary` decodes bool/int2/int4/int8/float4/
  float8/bytea and passes text/varchar/json/jsonb through as bytes.
- **Thread safety.** Handle lookup is mutex-protected; one `PGconn` at a time
  remains libpq's rule.

## Known limitations

- The bundled native libraries target Windows x64.
- Each worker has its own legacy pool state. Shared clients use a process-wide owner pool. Pipeline mode is internal to the shim.
- The shared wrapper supports one connection configuration at a time per process.
- If CP3 0.4.0 emits a duplicated `#include` for `postgres_shim.h` on a
  repeat build, run `cp3 clean` in the application directory before rebuilding.
  The test runner does this automatically.

PostgreSQL's license applies to the vendored runtime DLLs:

```
LICENSE: PostgreSQL License
The PostgreSQL global development group. All rights reserved.
```

## Project layout

```
postgres/
  src/
    index.cp3            # public API re-exports
    client.cp3           # connections + queries (async)
    pool.cp3             # the connection pool
    createclient.cp3     # createClient/PostgresClient wrapper (+ shared)
    result.cp3           # result inspection + diag
    params.cp3           # parameter factories (textParam, intParam, ...)
    conninfo.cp3         # conninfo string construction
    types.cp3            # libpq status constants
  native/
    include/
      postgres_shim.h    # shim header (passed to cp3 native-install)
      postgres/          # vendored libpq headers
    src/
      connections.cpp    # connection lifecycle, reactor sockets
      queries.cpp        # query dispatch, pipeline mode
      results.cpp        # result inspection, value decoders
      cancel.cpp         # PQcancel
      shim_internal.hpp  # shared state helpers
    lib/                 # libpostgres_shim.a, libpq import lib
    runtime/             # vendored DLLs
    build.ps1            # rebuild shim (+binding regeneration)
  tests/
    src/                 # staged suite (main.cp3 + stages/*.cp3)
    shared/              # 4-worker shared-pool harness (run-shared.ps1)
    run.ps1              # throwaway cluster + suite runner
  benchmark/
    cpp/  cp3/  node/    # libpq, this package, node-postgres
    run.py               # runs all three, prints a table
  package.json           # "type": "package", main: "src/index.cp3"
```

## License

The package source and shim are MIT licensed; see [LICENSE](LICENSE).

The binaries in `native/runtime/` are vendored from the PostgreSQL 17.x
Windows distribution and retain their upstream licenses. libpq is distributed
under the PostgreSQL License; OpenSSL, libintl, libiconv and the MinGW runtime
DLLs retain their respective upstream licenses.
