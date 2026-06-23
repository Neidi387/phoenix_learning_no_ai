defmodule PhoenixLearningNoAi.TodosFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `PhoenixLearningNoAi.Todos` context.
  """

  @doc """
  Generate a todo.
  """
  def todo_fixture(scope, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        description: "some description",
        title: "some title"
      })

    {:ok, todo} = PhoenixLearningNoAi.Todos.create_todo(scope, attrs)
    todo
  end
end
