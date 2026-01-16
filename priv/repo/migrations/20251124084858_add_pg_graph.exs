defmodule Roda.Repo.Migrations.AddPgGraph do
  use Ecto.Migration

  def change do
    create table(:nodes, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :type, :string
      add :metadata, :map

      add :orga_id, references(:organizations, type: :uuid)
      timestamps()
    end

    create table(:edges, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :type, :string
      add :metadata, :map
      add :source_id, references(:nodes, type: :uuid)
      add :target_id, references(:nodes, type: :uuid)

      add :orga_id, references(:organizations, type: :uuid)

      timestamps()
    end

    create index(:nodes, [:type])
    create index(:edges, [:source_id])
    create index(:edges, [:target_id])
    create index(:edges, [:type])
    create index(:edges, [:source_id, :target_id])
  end
end
