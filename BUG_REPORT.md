# Bug Report — phoenix_learning_no_ai

**Date:** 2026-06-22
**Server status:** Starts successfully, but with compile-time warnings and a hidden runtime crash.

---

## Bug 1 — `router.ex:66` — Two mistakes on one line

**File:** `lib/phoenix_learning_no_ai_web/router.ex`, line 66

**Current code:**
```elixir
live "todos_live/:id/show", TodoLiveIndex, :show
```

### Mistake A — Missing leading `/`
Every route path must begin with `/`. Without it, Phoenix emits:
```
warning: router paths should begin with a forward slash, got: "todos_live/:id/show"
```

### Mistake B — Wrong module name
`TodoLiveIndex` does not exist. The correct module (matching the other routes on lines 64–67) is `TodoLive.Show`.

**Fix:**
```elixir
live "/todos_live/:id/show", TodoLive.Show, :show
```

---

## Bug 2 — Route path mismatch (`/todos` vs `/todos_live`)

**Severity:** Compile-time warnings — navigation will silently break at runtime.

The router defines all todo routes under `/todos_live/...`:
```elixir
# router.ex lines 64–67
live "/todos_live",          TodoLive.Index, :index
live "/todos_live/new",      TodoLive.Index, :new
live "/todos_live/:id/show", TodoLive.Show,  :show
live "/todos_live/:id/edit", TodoLive.Index, :edit
```

But the LiveView files navigate to `/todos/...` via the `~p""` verified route sigil:

| File | Line | Path used |
|------|------|-----------|
| `todo_live/index.ex` | 13 | `~p"/todos/new"` |
| `todo_live/index.ex` | 22 | `~p"/todos/#{todo}"` |
| `todo_live/index.ex` | 28 | `~p"/todos/#{todo}"` |
| `todo_live/index.ex` | 30 | `~p"/todos/#{todo}/edit"` |
| `todo_live/show.ex`  | 14 | `~p"/todos"` |
| `todo_live/show.ex`  | 17 | `~p"/todos/#{@todo}/edit?return_to=show"` |
| `todo_live/show.ex`  | 58 | `~p"/todos"` |
| `todo_live/form.ex`  | 97 | `~p"/todos"` |
| `todo_live/form.ex`  | 98 | `~p"/todos/#{todo}"` |

The `~p""` sigil is Phoenix's verified route helper — it checks at compile time that the path exists in the router. Since `/todos` is never defined, all of these produce warnings.

**Fix (Option A — recommended):** Change the 4 router paths from `/todos_live` to `/todos`.

**Fix (Option B):** Change all `~p"/todos/..."` occurrences in the LiveView files to `~p"/todos_live/..."`.

Option A is less work (4 lines vs. 9+ occurrences across 3 files).

---

## Bug 3 — `repo.ex` — `all_by/2` is not a built-in Ecto function

**Severity:** Runtime crash — will occur the moment the todos list page is visited.

`todos.ex:44` calls:
```elixir
Repo.all_by(Todo, user_id: scope.user.id)
```

But `Ecto.Repo` has no `all_by/2` function. The built-in functions are `all/1`, `get_by!/2`, `insert/1`, etc. This is not caught at compile time — the server starts fine, but crashes with `UndefinedFunctionError` at runtime.

**Current `repo.ex`:**
```elixir
defmodule PhoenixLearningNoAi.Repo do
  use Ecto.Repo,
    otp_app: :phoenix_learning_no_ai,
    adapter: Ecto.Adapters.SQLite3
end
```

**Fix:** Add a custom `all_by/2` function to `repo.ex`:
```elixir
defmodule PhoenixLearningNoAi.Repo do
  use Ecto.Repo,
    otp_app: :phoenix_learning_no_ai,
    adapter: Ecto.Adapters.SQLite3

  def all_by(schema, clauses) do
    import Ecto.Query
    from(r in schema, where: ^clauses)
    |> all()
  end
end
```

> **Laravel analogy:** This is like adding a custom static method to a base Model class — you're extending the built-in Repo with a convenience query helper.

---

## Fix Order

| # | Bug | File | Impact if ignored |
|---|-----|------|-------------------|
| 1 | Missing `/` + wrong module on route | `router.ex:66` | Compile warning |
| 2 | Route path mismatch `/todos` vs `/todos_live` | `router.ex` or LiveView files | All todo navigation 404s |
| 3 | `Repo.all_by/2` undefined | `repo.ex` | Runtime crash on todos list |

Fix in this order. After each fix the dev server hot-reloads — watch the terminal for the warnings disappearing.
