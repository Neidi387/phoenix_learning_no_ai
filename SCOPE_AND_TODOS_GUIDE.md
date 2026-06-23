# Guide: Adding Admin/User Scope + Todo Authorization

This guide walks you through every step to implement:
- An `admin` role on User
- A `Scope` that knows if the caller is admin
- A `Todo` schema owned by a User
- A delete authorization rule: **owner OR admin can delete**

You write all the code yourself — the guide tells you what to create, where, and what commands to run.

---

## Mental Model (Laravel → Phoenix)

| Laravel concept | Phoenix equivalent |
|---|---|
| `$user->role` | `user.role` (a field on the User struct) |
| `Gate::define(...)` | Private `authorize/2` function inside the context |
| `Policy::before()` (admin bypass) | First pattern-match clause in `authorize/2` |
| Middleware / `$this->authorize()` | The context function calls `authorize/2` before touching the DB |
| Service Provider | Nothing — Phoenix context files are plain modules |

---

## Overview of what you will build

```
Step 1  — Migration: add `role` column to users table
Step 2  — Edit user.ex: add role field + a changeset for it
Step 3  — Edit scope.ex: add admin? field, derive it from user.role
Step 4  — Migration: create todos table
Step 5  — Create todos/todo.ex (the schema)
Step 6  — Create todos.ex (the context — business logic lives here)
Step 7  — Wire it into the router and create a controller
```

---

## Step 1 — Migration: add `role` to users

### What is a migration in Phoenix?

Same as Laravel migrations. Ecto tracks which have run. You generate them with a mix task.

### Command

```bash
mix ecto.gen.migration add_role_to_users
```

This creates a file like `priv/repo/migrations/20260622120000_add_role_to_users.exs`.  
Open it. You will see an empty `change/0` function. Fill it in:

```elixir
def change do
  alter table(:users) do
    add :role, :string, null: false, default: "user"
  end
end
```

**Why plain string and not an enum?**  
SQLite (which this project uses) handles strings simply. A plain string with `default: "user"` means every existing user row automatically becomes a regular user — no data migration needed.

### Run the migration

```bash
mix ecto.migrate
```

---

## Step 2 — Edit `lib/phoenix_learning_no_ai/accounts/user.ex`

### Add the field to the schema block

Find the `schema "users" do` block. Add one line inside it:

```elixir
field :role, :string, default: "user"
```

After editing, the schema block looks like this:

```elixir
schema "users" do
  field :email, :string
  field :password, :string, virtual: true, redact: true
  field :hashed_password, :string, redact: true
  field :confirmed_at, :utc_datetime
  field :authenticated_at, :utc_datetime, virtual: true
  field :role, :string, default: "user"   # <-- add this

  timestamps(type: :utc_datetime)
end
```

### Add a changeset for changing roles

Add this **new function** at the bottom of the module (before the closing `end`):

```elixir
@valid_roles ~w(user admin)

def role_changeset(user, attrs) do
  user
  |> cast(attrs, [:role])
  |> validate_inclusion(:role, @valid_roles)
end
```

**Why a separate changeset?**  
The existing `email_changeset` and `password_changeset` functions do NOT cast `:role`. That means a user registering cannot set themselves as admin. Only code that explicitly calls `role_changeset` can change the role — for example, a seed script or a future admin panel.

---

## Step 3 — Edit `lib/phoenix_learning_no_ai/accounts/scope.ex`

This is the key file for authorization. Right now it only holds the user. You will add an `admin?` field that is derived once when the scope is created.

**Before:**
```elixir
defstruct user: nil

def for_user(%User{} = user) do
  %__MODULE__{user: user}
end
```

**After:**
```elixir
defstruct user: nil, admin?: false

def for_user(%User{} = user) do
  %__MODULE__{
    user: user,
    admin?: user.role == "admin"
  }
end
```

**Why derive it here?**  
Every request in your app calls `Scope.for_user(user)` once when the session loads (in `user_auth.ex`). By computing `admin?` here, you never need to check `user.role` anywhere else. Controllers, LiveViews, and contexts all just check `scope.admin?`.

**Does `user_auth.ex` need changes?**  
No. `user_auth.ex` already loads the full User struct from the database and passes it to `Scope.for_user/1`. Once you ran the migration in Step 1 and added the field in Step 2, Ecto automatically includes `:role` in that struct.

---

## Step 4 — Migration: create the todos table

### Command

```bash
mix ecto.gen.migration create_todos
```

Open the generated file in `priv/repo/migrations/` and fill in:

```elixir
def change do
  create table(:todos) do
    add :title, :string, null: false
    add :done, :boolean, null: false, default: false
    add :user_id, references(:users, on_delete: :delete_all), null: false

    timestamps(type: :utc_datetime)
  end

  create index(:todos, [:user_id])
end
```

**Key point — `references(:users, on_delete: :delete_all)`:**  
This is the FK constraint. `on_delete: :delete_all` means when a user is deleted, all their todos are deleted automatically at the database level. Phoenix/Ecto convention.

### Run it

```bash
mix ecto.migrate
```

---

## Step 5 — Create the Todo schema

Create a new **directory** first, then the file:

```
lib/phoenix_learning_no_ai/todos/todo.ex
```

You need to create the `todos/` directory manually (or just create the file and your editor will prompt you). There is no mix command for this.

```elixir
defmodule PhoenixLearningNoAi.Todos.Todo do
  use Ecto.Schema
  import Ecto.Changeset

  alias PhoenixLearningNoAi.Accounts.User

  schema "todos" do
    field :title, :string
    field :done, :boolean, default: false
    belongs_to :user, User

    timestamps(type: :utc_datetime)
  end

  def changeset(todo, attrs) do
    todo
    |> cast(attrs, [:title, :done])
    |> validate_required([:title])
    |> validate_length(:title, max: 255)
  end
end
```

**Why is `user_id` not in `cast/2`?**  
The changeset only accepts `:title` and `:done` from user input. The `user_id` is set by the context in Step 6 using `%Todo{user_id: user.id}` before the changeset runs. This prevents a malicious request from claiming ownership of another user's todo.

---

## Step 6 — Create the Todos context

Create this file: `lib/phoenix_learning_no_ai/todos.ex`

This is the **context** — in Laravel terms, it is your service layer / repository. All business logic for todos lives here.

```elixir
defmodule PhoenixLearningNoAi.Todos do
  import Ecto.Query, warn: false

  alias PhoenixLearningNoAi.Repo
  alias PhoenixLearningNoAi.Todos.Todo
  alias PhoenixLearningNoAi.Accounts.Scope

  # List all todos belonging to the current user.
  def list_todos(%Scope{user: user}) do
    Repo.all(from t in Todo, where: t.user_id == ^user.id, order_by: [asc: t.inserted_at])
  end

  # Fetch a single todo by id. Raises Ecto.NoResultsError if not found.
  def get_todo!(id), do: Repo.get!(Todo, id)

  # Create a todo. user_id is pinned from the scope — not from user input.
  def create_todo(%Scope{user: user}, attrs) do
    %Todo{user_id: user.id}
    |> Todo.changeset(attrs)
    |> Repo.insert()
  end

  # Update a todo — only if the caller is authorized.
  def update_todo(%Scope{} = scope, %Todo{} = todo, attrs) do
    with :ok <- authorize(scope, todo) do
      todo
      |> Todo.changeset(attrs)
      |> Repo.update()
    end
  end

  # Delete a todo — only if the caller is authorized.
  def delete_todo(%Scope{} = scope, %Todo{} = todo) do
    with :ok <- authorize(scope, todo) do
      Repo.delete(todo)
    end
  end

  # --- Authorization ---

  # Admins can do anything.
  defp authorize(%Scope{admin?: true}, _todo), do: :ok

  # Owners can manage their own todos.
  # Note: `user_id` appears on BOTH sides of the match — Elixir pins the variable
  # from the left struct and checks it equals the value in the right struct.
  defp authorize(%Scope{user: %{id: user_id}}, %Todo{user_id: user_id}), do: :ok

  # Everyone else is unauthorized.
  defp authorize(_scope, _todo), do: {:error, :unauthorized}
end
```

### Understanding the `authorize/2` pattern matching

This is idiomatic Elixir. The three function clauses are tried in order:

1. **`admin?: true`** — if the scope has `admin?: true`, allow immediately, ignore the todo
2. **`user_id` pin** — Elixir sees the same variable name `user_id` in both patterns. It binds `user_id` from the scope's user, then checks the todo's `user_id` matches. If they match, allow.
3. **Catch-all** — anything else gets `{:error, :unauthorized}`

The `with :ok <- authorize(scope, todo)` in `delete_todo` means:
- If `authorize` returns `:ok`, continue into `Repo.delete(todo)`
- If it returns `{:error, :unauthorized}`, the whole function returns `{:error, :unauthorized}` without touching the database

---

## Step 7 — Router and Controller

### Add the route

Open `lib/phoenix_learning_no_ai_web/router.ex`. Find the pipeline block that uses `require_authenticated_user`. Inside it, add:

```elixir
resources "/todos", TodoController, except: [:show]
```

`resources` is a Phoenix macro that generates these routes automatically:
- `GET /todos` → `index`
- `GET /todos/new` → `new`
- `POST /todos` → `create`
- `GET /todos/:id/edit` → `edit`
- `PUT/PATCH /todos/:id` → `update`
- `DELETE /todos/:id` → `delete`

### Create the controller

Create `lib/phoenix_learning_no_ai_web/controllers/todo_controller.ex`:

```elixir
defmodule PhoenixLearningNoAiWeb.TodoController do
  use PhoenixLearningNoAiWeb, :controller

  alias PhoenixLearningNoAi.Todos
  alias PhoenixLearningNoAi.Todos.Todo

  def index(conn, _params) do
    todos = Todos.list_todos(conn.assigns.current_scope)
    render(conn, :index, todos: todos)
  end

  def new(conn, _params) do
    changeset = Todo.changeset(%Todo{}, %{})
    render(conn, :new, changeset: changeset)
  end

  def create(conn, %{"todo" => todo_params}) do
    case Todos.create_todo(conn.assigns.current_scope, todo_params) do
      {:ok, _todo} ->
        conn
        |> put_flash(:info, "Todo created.")
        |> redirect(to: ~p"/todos")

      {:error, changeset} ->
        render(conn, :new, changeset: changeset)
    end
  end

  def edit(conn, %{"id" => id}) do
    todo = Todos.get_todo!(id)
    changeset = Todo.changeset(todo, %{})
    render(conn, :edit, todo: todo, changeset: changeset)
  end

  def update(conn, %{"id" => id, "todo" => todo_params}) do
    todo = Todos.get_todo!(id)

    case Todos.update_todo(conn.assigns.current_scope, todo, todo_params) do
      {:ok, _todo} ->
        conn
        |> put_flash(:info, "Todo updated.")
        |> redirect(to: ~p"/todos")

      {:error, :unauthorized} ->
        conn
        |> put_flash(:error, "You are not allowed to edit this todo.")
        |> redirect(to: ~p"/todos")

      {:error, changeset} ->
        render(conn, :edit, todo: todo, changeset: changeset)
    end
  end

  def delete(conn, %{"id" => id}) do
    todo = Todos.get_todo!(id)

    case Todos.delete_todo(conn.assigns.current_scope, todo) do
      {:ok, _todo} ->
        conn
        |> put_flash(:info, "Todo deleted.")
        |> redirect(to: ~p"/todos")

      {:error, :unauthorized} ->
        conn
        |> put_flash(:error, "You are not allowed to delete this todo.")
        |> redirect(to: ~p"/todos")
    end
  end
end
```

**Notice:** The controller never checks `scope.admin?` or compares user IDs. It just calls the context and pattern-matches the result. Authorization is entirely the context's responsibility.

You will also need a view/template file (`todo_html.ex` and `todo_html/` templates), but that is presentation — the authorization logic is fully in place with Steps 1–7 above.

---

## Testing it manually in IEx

Start an interactive Elixir shell with your app loaded:

```bash
iex -S mix
```

### Make a user an admin

```elixir
alias PhoenixLearningNoAi.{Repo, Accounts}
alias PhoenixLearningNoAi.Accounts.User

user = Repo.get_by!(User, email: "you@example.com")
Repo.update!(User.role_changeset(user, %{role: "admin"}))
```

### Verify the scope sees it

```elixir
alias PhoenixLearningNoAi.Accounts.Scope
admin_scope = Scope.for_user(user)
admin_scope.admin?   # => true
```

### Test authorization

```elixir
alias PhoenixLearningNoAi.{Todos, Accounts.Scope}

# Create a regular user scope
other_user = Repo.get_by!(User, email: "other@example.com")
other_scope = Scope.for_user(other_user)

# Get a todo that belongs to admin user
todo = Todos.get_todo!(1)

# Regular user trying to delete admin's todo → unauthorized
Todos.delete_todo(other_scope, todo)   # => {:error, :unauthorized}

# Admin deleting anyone's todo → ok
Todos.delete_todo(admin_scope, todo)   # => {:ok, %Todo{...}}
```

---

## Summary of files you create/edit

| Action | File |
|--------|------|
| **Edit** | `lib/phoenix_learning_no_ai/accounts/user.ex` |
| **Edit** | `lib/phoenix_learning_no_ai/accounts/scope.ex` |
| **Create** | `priv/repo/migrations/<ts>_add_role_to_users.exs` |
| **Create** | `priv/repo/migrations/<ts>_create_todos.exs` |
| **Create** | `lib/phoenix_learning_no_ai/todos/todo.ex` |
| **Create** | `lib/phoenix_learning_no_ai/todos.ex` |
| **Edit** | `lib/phoenix_learning_no_ai_web/router.ex` |
| **Create** | `lib/phoenix_learning_no_ai_web/controllers/todo_controller.ex` |

Commands used:
```bash
mix ecto.gen.migration add_role_to_users
mix ecto.gen.migration create_todos
mix ecto.migrate
iex -S mix          # for manual testing
mix test            # run the test suite
```
