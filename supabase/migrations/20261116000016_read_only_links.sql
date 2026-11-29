-- 0016: read-only links to a gift list, for people without an account. Run after 15.
-- You make one link per person you want to share with (a label such as "Grandma" helps you remember), choose how long it works,
-- and can turn any link off at any time. Whoever has the link sees the list and nothing else: they cannot tick, add, edit or
-- see who bought what, and they never see surprise gifts that other people added for you.

create table public.list_shares (
  id             uuid primary key default gen_random_uuid(),
  owner_id       uuid not null references public.profiles(id) on delete cascade,
  label          text not null check (char_length(btrim(label)) between 1 and 60),
  -- 64 random hex characters (about 244 bits): impossible to guess. Only the owner can read their own links.
  token          text not null unique default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  created_at     timestamptz not null default now(),
  expires_at     timestamptz,                      -- null = never expires
  revoked_at     timestamptz,
  views          int not null default 0,
  last_viewed_at timestamptz
);
create index list_shares_owner_idx on public.list_shares (owner_id);
alter table public.list_shares enable row level security;
revoke all on public.list_shares from anon, authenticated;
grant select (id, owner_id, label, token, created_at, expires_at, revoked_at, views, last_viewed_at) on public.list_shares to authenticated;
create policy list_shares_select on public.list_shares for select to authenticated using (owner_id = (select private.me()));

-- Make a link. p_days = how many days it works (1 to 365), or null for no end date.
create function public.create_list_share(p_label text, p_days int) returns table (id uuid, token text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.me(); v_label text := btrim(coalesce(p_label, ''));
begin
  if v_me is null then raise exception 'Please sign in again.'; end if;
  if char_length(v_label) not between 1 and 60 then raise exception 'Give the link a name (1 to 60 characters), for example the person it is for.'; end if;
  if p_days is not null and p_days not between 1 and 365 then raise exception 'A link can last 1 to 365 days, or have no end.'; end if;
  perform private.throttle('share', 30, interval '1 hour');
  if (select count(*) from public.list_shares s where s.owner_id = v_me and s.revoked_at is null and (s.expires_at is null or s.expires_at > now())) >= 20 then
    raise exception 'You already have 20 links that work. Turn some off first.';
  end if;
  delete from public.list_shares s where s.owner_id = v_me and (s.revoked_at < now() - interval '30 days' or s.expires_at < now() - interval '30 days');   -- tidy up old ones
  return query
    insert into public.list_shares as n (owner_id, label, expires_at)
    values (v_me, v_label, case when p_days is null then null else now() + make_interval(days => p_days) end)
    returning n.id, n.token, n.expires_at;
end $$;

create function public.revoke_list_share(p_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.list_shares set revoked_at = now() where id = p_id and owner_id = private.me() and revoked_at is null
$$;

-- What the link shows. Works without signing in. Returns null for a wrong, expired or turned-off link (the same answer for all three).
create function public.get_shared_list(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_share public.list_shares;
begin
  if p_token is null or char_length(p_token) <> 64 then return null; end if;
  select * into v_share from public.list_shares s
   where s.token = p_token and s.revoked_at is null and (s.expires_at is null or s.expires_at > now());
  if not found then return null; end if;
  update public.list_shares set views = views + 1, last_viewed_at = now()
   where id = v_share.id and (last_viewed_at is null or last_viewed_at < now() - interval '1 minute');      -- counts visits, not every refresh
  return jsonb_build_object(
    'name', (select p.first_name from public.profiles p where p.id = v_share.owner_id),
    'expires_at', v_share.expires_at,
    'gifts', coalesce((
      select jsonb_agg(jsonb_build_object('name', g.name, 'price', g.price, 'link', g.link, 'notes', g.notes,
                                          'kind', g.kind, 'name2', g.name2, 'price2', g.price2, 'link2', g.link2, 'notes2', g.notes2, 'more', g.more)
                       order by g.position, g.created_at)
        from public.gifts g
       where g.owner_id = v_share.owner_id and g.created_by = g.owner_id        -- never the surprise gifts other people added
    ), '[]'::jsonb));
end $$;

revoke all on function public.create_list_share(text, int), public.revoke_list_share(uuid), public.get_shared_list(text) from public, anon, authenticated;
grant execute on function public.create_list_share(text, int), public.revoke_list_share(uuid) to authenticated;
grant execute on function public.get_shared_list(text) to anon, authenticated;
