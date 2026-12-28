-- ============================================================================
-- SetMeFit Phase 1 Proposal: setmefit.activity_sessions
-- Status: PROPOSAL ONLY (Do not execute automatically)
-- Purpose: Session-level activity history across all 6 SetMeFit pillars while
--          preserving setmefit.activity_logs as the daily aggregate table.
-- ============================================================================

create table if not exists setmefit.activity_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  activity_date date not null,
  category text not null check (
    category in (
      'walking',
      'running_jogging',
      'cycling',
      'workout_gym',
      'yoga_flexibility',
      'sports_other'
    )
  ),
  status text not null default 'completed' check (
    status in ('idle', 'active', 'paused', 'completed', 'cancelled')
  ),
  source text not null default 'manual' check (
    source in ('manual', 'gps', 'health_connect')
  ),
  subtype text,
  started_at timestamptz not null,
  ended_at timestamptz,
  duration_seconds integer not null default 0 check (duration_seconds >= 0),
  steps integer check (steps is null or steps >= 0),
  distance_km numeric(8, 3) check (distance_km is null or distance_km >= 0),
  calories_kcal integer check (calories_kcal is null or calories_kcal >= 0),
  average_speed_kmh numeric(6, 2) check (average_speed_kmh is null or average_speed_kmh >= 0),
  route_points jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_activity_sessions_user_date
  on setmefit.activity_sessions (user_id, activity_date desc);

create index if not exists idx_activity_sessions_user_category_date
  on setmefit.activity_sessions (user_id, category, activity_date desc);

alter table setmefit.activity_sessions enable row level security;

create policy "Users can view own activity sessions"
  on setmefit.activity_sessions
  for select
  to authenticated
  using (auth.uid() = user_id);

create policy "Users can insert own activity sessions"
  on setmefit.activity_sessions
  for insert
  to authenticated
  with check (auth.uid() = user_id);

create policy "Users can update own activity sessions"
  on setmefit.activity_sessions
  for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy "Users can delete own activity sessions"
  on setmefit.activity_sessions
  for delete
  to authenticated
  using (auth.uid() = user_id);
