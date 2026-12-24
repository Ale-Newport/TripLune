from __future__ import annotations

import uuid

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import MemberRole, Trip, TripMember, User

RANK = {MemberRole.viewer: 0, MemberRole.editor: 1, MemberRole.owner: 2}


async def member_role(session: AsyncSession, trip_id: uuid.UUID, user_id: uuid.UUID) -> MemberRole | None:
    row = (
        await session.execute(
            select(TripMember.role).where(TripMember.trip_id == trip_id, TripMember.user_id == user_id)
        )
    ).scalar_one_or_none()
    return MemberRole(row) if row else None


async def require_trip(
    session: AsyncSession, trip_id: uuid.UUID, user: User, minimum: MemberRole = MemberRole.viewer
) -> tuple[Trip, MemberRole]:
    """Load a trip the user can access with at least ``minimum`` role. 404 (not 403) for strangers to avoid leaking ids."""
    trip = await session.get(Trip, trip_id)
    role = await member_role(session, trip_id, user.id) if trip else None
    if trip is None or trip.deleted or role is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Trip not found")
    if RANK[role] < RANK[minimum]:
        raise HTTPException(status.HTTP_403_FORBIDDEN, f"This action needs the {minimum.value} role")
    return trip, role


async def trip_ids_for(session: AsyncSession, user_id: uuid.UUID) -> list[uuid.UUID]:
    rows = await session.execute(select(TripMember.trip_id).where(TripMember.user_id == user_id))
    return list(rows.scalars())
