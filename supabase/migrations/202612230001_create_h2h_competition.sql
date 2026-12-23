-- Elite Head to Head competition
create table if not exists public.h2h_matches (
 id uuid primary key default gen_random_uuid(),
 challenger text not null,
 opponent text not null,
 status text not null default 'pending' check (status in ('pending','accepted','rejected','awaiting_confirmation','confirmed','cancelled')),
 challenger_score integer,
 opponent_score integer,
 submitted_by uuid references auth.users(id),
 confirmed_by uuid references auth.users(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 confirmed_at timestamptz,
 constraint h2h_distinct_players check (challenger <> opponent),
 constraint h2h_nonnegative_scores check (
  (challenger_score is null and opponent_score is null) or
  (challenger_score >= 0 and opponent_score >= 0)
 )
);
create index if not exists h2h_matches_status_created_idx on public.h2h_matches(status, created_at desc);
create index if not exists h2h_matches_players_idx on public.h2h_matches(challenger, opponent);
alter table public.h2h_matches enable row level security;
revoke all on table public.h2h_matches from anon, authenticated;
grant select on table public.h2h_matches to anon, authenticated;
grant select, insert, update on table public.h2h_matches to authenticated;
drop policy if exists "H2H results are publicly readable" on public.h2h_matches;
create policy "H2H results are publicly readable" on public.h2h_matches for select to anon, authenticated using (true);
drop policy if exists "League admins manage H2H matches" on public.h2h_matches;
create policy "League admins manage H2H matches" on public.h2h_matches for all to authenticated
using (exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())))
with check (exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())));
