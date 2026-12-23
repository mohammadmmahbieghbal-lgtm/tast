-- Independent H2H player identity and two-party confirmation
create table if not exists public.h2h_player_claims (
 user_id uuid primary key references auth.users(id) on delete cascade,
 player_name text not null,
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 created_at timestamptz not null default now(),
 reviewed_at timestamptz
);
create table if not exists public.h2h_player_accounts (
 player_name text primary key,
 user_id uuid not null unique references auth.users(id) on delete cascade,
 linked_at timestamptz not null default now()
);
alter table public.h2h_player_claims enable row level security;
alter table public.h2h_player_accounts enable row level security;
revoke all on public.h2h_player_claims,public.h2h_player_accounts from anon,authenticated;
grant select,insert on public.h2h_player_claims to authenticated;
grant select on public.h2h_player_accounts to authenticated;
grant select,insert,update,delete on public.h2h_player_claims to authenticated;
grant select,insert,update,delete on public.h2h_player_accounts to authenticated;
grant select on public.h2h_player_claims to anon;
create policy "players read own claims" on public.h2h_player_claims for select to authenticated using(user_id=(select auth.uid()));
create policy "players submit own claim" on public.h2h_player_claims for insert to authenticated with check(user_id=(select auth.uid()) and status='pending');
create policy "admins manage claims" on public.h2h_player_claims for all to authenticated using(exists(select 1 from public.admin_users a where a.user_id=(select auth.uid()))) with check(exists(select 1 from public.admin_users a where a.user_id=(select auth.uid())));
create policy "players read own linked account" on public.h2h_player_accounts for select to authenticated using(user_id=(select auth.uid()));
create policy "admins manage player accounts" on public.h2h_player_accounts for all to authenticated using(exists(select 1 from public.admin_users a where a.user_id=(select auth.uid()))) with check(exists(select 1 from public.admin_users a where a.user_id=(select auth.uid())));
alter table public.h2h_matches add column if not exists result_submitted_by uuid references auth.users(id);
revoke insert,update,delete on public.h2h_matches from authenticated;
grant insert on public.h2h_matches to authenticated;
grant update(status,challenger_score,opponent_score,result_submitted_by,confirmed_by,confirmed_at,updated_at) on public.h2h_matches to authenticated;
create policy "linked players create own challenges" on public.h2h_matches for insert to authenticated with check(status='pending' and submitted_by=(select auth.uid()) and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name=challenger) and exists(select 1 from public.h2h_player_accounts p where p.player_name=opponent));
create policy "invited player responds to challenge" on public.h2h_matches for update to authenticated using(status='pending' and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name=opponent)) with check(status in ('accepted','rejected') and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name=opponent));
create policy "participants submit match result" on public.h2h_matches for update to authenticated using(status='accepted' and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name in(challenger,opponent))) with check(status='awaiting_confirmation' and result_submitted_by=(select auth.uid()) and challenger_score>=0 and opponent_score>=0 and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name in(challenger,opponent)));
create policy "opponent confirms submitted result" on public.h2h_matches for update to authenticated using(status='awaiting_confirmation' and result_submitted_by<>(select auth.uid()) and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name in(challenger,opponent))) with check(status='confirmed' and confirmed_by=(select auth.uid()) and result_submitted_by<>(select auth.uid()) and exists(select 1 from public.h2h_player_accounts p where p.user_id=(select auth.uid()) and p.player_name in(challenger,opponent)));
create or replace function public.enforce_h2h_player_transition() returns trigger language plpgsql security invoker set search_path='' as $$
declare v_uid uuid := (select auth.uid()); v_is_admin boolean;
begin
 select exists(select 1 from public.admin_users a where a.user_id=v_uid) into v_is_admin;
 if v_is_admin then return new; end if;
 if old.status='pending' then
  if not exists(select 1 from public.h2h_player_accounts p where p.user_id=v_uid and p.player_name=old.opponent) or new.status not in('accepted','rejected') or new.challenger_score is distinct from old.challenger_score or new.opponent_score is distinct from old.opponent_score then raise exception 'Only the invited player can accept or reject this challenge'; end if;
 elsif old.status='accepted' then
  if not exists(select 1 from public.h2h_player_accounts p where p.user_id=v_uid and p.player_name in(old.challenger,old.opponent)) or new.status<>'awaiting_confirmation' or new.result_submitted_by is distinct from v_uid or new.challenger_score is null or new.opponent_score is null or new.challenger_score<0 or new.opponent_score<0 then raise exception 'A participant must submit a valid score'; end if;
 elsif old.status='awaiting_confirmation' then
  if old.result_submitted_by=v_uid or not exists(select 1 from public.h2h_player_accounts p where p.user_id=v_uid and p.player_name in(old.challenger,old.opponent)) or new.status<>'confirmed' or new.confirmed_by is distinct from v_uid or new.challenger_score is distinct from old.challenger_score or new.opponent_score is distinct from old.opponent_score then raise exception 'Only the other participant can confirm without changing the score'; end if;
 else raise exception 'This match can no longer be changed by players';
 end if;
 new.updated_at=now(); return new;
end; $$;
drop trigger if exists h2h_player_transition_guard on public.h2h_matches;
create trigger h2h_player_transition_guard before update on public.h2h_matches for each row execute function public.enforce_h2h_player_transition();
