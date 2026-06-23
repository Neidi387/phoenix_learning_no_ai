defmodule PhoenixLearningNoAiWeb.PageController do
  use PhoenixLearningNoAiWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
