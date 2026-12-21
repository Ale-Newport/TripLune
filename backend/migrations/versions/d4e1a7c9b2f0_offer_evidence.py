"""offer evidence (Travel Evidence Protocol)

Revision ID: d4e1a7c9b2f0
Revises: c1787389903d
Create Date: 2026-12-21 10:00:00
"""
from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "d4e1a7c9b2f0"
down_revision: str | Sequence[str] | None = "c1787389903d"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("offers", sa.Column("evidence", sa.JSON().with_variant(postgresql.JSONB(), "postgresql"), nullable=True))


def downgrade() -> None:
    op.drop_column("offers", "evidence")
