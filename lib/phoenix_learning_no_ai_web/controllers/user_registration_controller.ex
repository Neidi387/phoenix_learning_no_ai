defmodule PhoenixLearningNoAiWeb.UserRegistrationController do
  # Like "extends Controller" in Laravel — imports conn helpers, render, redirect, etc.
  use PhoenixLearningNoAiWeb, :controller

  # Shortcuts so we can write "Accounts" instead of the full module path (like "use App\Services\Accounts")
  alias PhoenixLearningNoAi.Accounts
  alias PhoenixLearningNoAi.Accounts.User

  # GET /users/register — equivalent to Laravel's create() action: just shows the empty form
  def new(conn, _params) do
    # Build an empty changeset (like "new User()" in Laravel) to give the form a blank slate with no errors
    changeset = Accounts.change_user_email(%User{})
    # Render the :new template, passing the changeset — like return view('register', compact('changeset'))
    render(conn, :new, changeset: changeset)
  end

  # POST /users/register — equivalent to Laravel's store() action: validates and saves the new user
  # Pattern matching extracts the nested "user" key from params right in the function signature
  # (like $request->input('user') but done at the call site)
  def create(conn, %{"user" => user_params}) do
    case Accounts.register_user(user_params) do
      # Happy path: user was created successfully
      {:ok, user} ->
        # Send a magic-link confirmation email; the lambda builds the URL from the token
        {:ok, _} =
          Accounts.deliver_login_instructions(
            user,
            &url(~p"/users/log-in/#{&1}")
          )

        conn
        # Flash a success message — like Session::flash('info', '...') in Laravel
        |> put_flash(
          :info,
          "An email was sent to #{user.email}, please access it to confirm your account."
        )
        # Redirect to login — like return redirect()->route('login')
        |> redirect(to: ~p"/users/log-in")

      # Sad path: validation failed — changeset now carries the errors (like $errors in Laravel)
      {:error, %Ecto.Changeset{} = changeset} ->
        # Re-render the form with the error-laden changeset so the user sees what went wrong
        render(conn, :new, changeset: changeset)
    end
  end
end
