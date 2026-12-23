"""offers.external_id as text: LiteAPI rate ids are longer than 255 characters

Revision ID: f3a9c1e5b7d2
Revises: e7b2c4d9a1f3
Create Date: 2026-12-23 17:00:00
"""
from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "f3a9c1e5b7d2"
down_revision: str | Sequence[str] | None = "e7b2c4d9a1f3"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.alter_column("offers", "external_id", type_=sa.Text(), existing_type=sa.String(255), existing_nullable=True)


def downgrade() -> None:
    # Rows with longer ids (LiteAPI rates) can't go back to varchar(255); cut them rather than fail the downgrade.
    op.execute("UPDATE offers SET external_id = left(external_id, 255) WHERE length(external_id) > 255")
    op.alter_column("offers", "external_id", type_=sa.String(255), existing_type=sa.Text(), existing_nullable=True)
