defmodule Roda.Repo.Migrations.AddGroupeType do
  use Ecto.Migration

  def change do
    alter table(:projects) do
      add :type, :string, default: true
    end
  end
end
