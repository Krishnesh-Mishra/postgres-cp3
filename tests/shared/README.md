# Shared-pool worker harness

Multi-worker proof for `createClient(..., { shared: true })`
(`src/createclient.cp3`). Four inline `Worker`s (see the header of
`main.cp3` for why inline rather than file-form on cp3 0.4.0) each call
`createClientWithOptions` with the same env-derived conninfo and
`shared: true`; the supervisor asserts one underlying pool via
`pg_stat_activity` backend counts (8 concurrent `pg_sleep` queries
across the workers cap at `poolSize` backends only if the pool is
shared), concurrent-query agreement, the different-conninfo-while-alive
error, refcounted close (one close leaves the others working, the last
close ends the pool, a fresh create re-creates it), and dead-server
rejection with successful retry.

## Run

```bash
pwsh -File tests/shared/run-shared.ps1            # own Docker postgres:17 on 55432
pwsh -File tests/shared/run-shared.ps1 -NoStart -Port 5432   # reuse a running server
```

The script starts only its own container (`cp3-postgres-shared-test`)
and removes it afterwards. Configuration comes from the same `CP3_PG_*`
variables as the main suite (`tests/src/support/env.cp3`).

Requires a cp3 build with the `SharedResource` runtime
(`std/concurrency`). On stock cp3 0.4.0 the harness does not compile
(`CP3601: cannot find module 'std/concurrency'`); see the header of
`src/createclient.cp3` for the assumed surface and `../../README.md`
("createClient wrapper") for the v1 one-shared-pool semantics.
