-- 0017: read-only links hide gifts that are already bought, and a link can optionally let its holder tick gifts off. Run after 16.
--   * People with a link never see gifts (or parts of gifts) that someone else already bought, so nobody buys the same thing twice.
--   * A link made with "can tick off" lets the person mark what they bought, with no account. Their ticks count like anyone's:
--     your group sees the gift as bought, and it disappears for every other link holder.
--   * The owner never sees any of this: opening your own link while signed in shows every gift and cannot tick.

alter table public.list_shares add column can_tick boolean not null default false;
grant select (can_tick) on public.list_shares to authenticated;

-- A tick made through a link belongs to the link (bought_by stays empty).
alter table public.purchases add column share_id uuid references public.list_shares(id) on delete cascade;
create index purchases_share_idx on public.purchases (share_id) where share_id is not null;

-- Making a link now says whether it can tick. (Replaces the version from 0016.)
drop function public.create_list_share(text, int);
create function public.create_list_share(p_label text, p_days int, p_can_tick boolean default false) returns table (id uuid, token text, expires_at timestamptz)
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
  -- tidy up old links, but never one that holds ticks (deleting it would un-tick those gifts)
  delete from public.list_shares s where s.owner_id = v_me and (s.revoked_at < now() - interval '30 days' or s.expires_at < now() - interval '30 days')
    and not exists (select 1 from public.purchases p where p.share_id = s.id);
  return query
    insert into public.list_shares as n (owner_id, label, expires_at, can_tick)
    values (v_me, v_label, case when p_days is null then null else now() + make_interval(days => p_days) end, coalesce(p_can_tick, false))
    returning n.id, n.token, n.expires_at;
end $$;
revoke all on function public.create_list_share(text, int, boolean) from public, anon, authenticated;
grant execute on function public.create_list_share(text, int, boolean) to authenticated;

-- What a link shows: gifts still to buy, split into parts. Parts someone else already bought are left out, and so is a whole "or" gift
-- once any choice was bought. A part ticked through THIS link stays visible (mine = true) so it can be un-ticked.
create or replace function public.get_shared_list(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_share public.list_shares; v_owner boolean;
begin
  if p_token is null or char_length(p_token) <> 64 then return null; end if;
  select * into v_share from public.list_shares s
   where s.token = p_token and s.revoked_at is null and (s.expires_at is null or s.expires_at > now());
  if not found then return null; end if;
  v_owner := private.me() is not distinct from v_share.owner_id;       -- the owner sees every gift (they must never learn what is bought)
  update public.list_shares set views = views + 1, last_viewed_at = now()
   where id = v_share.id and (last_viewed_at is null or last_viewed_at < now() - interval '1 minute');
  return jsonb_build_object(
    'name', (select p.first_name from public.profiles p where p.id = v_share.owner_id),
    'expires_at', v_share.expires_at,
    'can_tick', v_share.can_tick and not v_owner,
    'owner_view', v_owner,
    'gifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'parts', t.parts) order by t.position, t.created_at)
        from (
          select g.id, g.kind, g.position, g.created_at,
            (select coalesce(jsonb_agg(jsonb_build_object('part', s.n, 'name', s.pname, 'price', s.pprice, 'link', s.plink, 'notes', s.pnotes, 'mine', s.is_mine) order by s.n), '[]'::jsonb)
               from (
                 select n,
                   case n when 1 then g.name when 2 then g.name2 else g.more -> (n - 3) ->> 'name' end as pname,
                   case n when 1 then g.price when 2 then g.price2 else nullif(g.more -> (n - 3) ->> 'price', '')::numeric end as pprice,
                   case n when 1 then g.link when 2 then g.link2 else g.more -> (n - 3) ->> 'link' end as plink,
                   case n when 1 then g.notes when 2 then g.notes2 else g.more -> (n - 3) ->> 'notes' end as pnotes,
                   case when g.kind = 'or' then exists (select 1 from public.purchases p where p.gift_id = g.id and p.share_id = v_share.id)
                        else exists (select 1 from public.purchases p where p.gift_id = g.id and p.part = n and p.share_id = v_share.id) end as is_mine,
                   case when g.kind = 'or' then exists (select 1 from public.purchases p where p.gift_id = g.id and p.share_id is distinct from v_share.id)
                        else exists (select 1 from public.purchases p where p.gift_id = g.id and p.part = n and p.share_id is distinct from v_share.id) end as is_taken
                   from generate_series(1, private.gift_parts(g.kind, g.more)) n
               ) s
              where v_owner or not s.is_taken) as parts
            from public.gifts g
           where g.owner_id = v_share.owner_id and g.created_by = g.owner_id        -- never the surprise gifts other people added
        ) t
       where jsonb_array_length(t.parts) > 0
    ), '[]'::jsonb));
end $$;

-- Ticking (or un-ticking) a gift through a link that allows it. Works without an account.
create function public.share_tick(p_token text, p_gift uuid, p_part int, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v_share public.list_shares; v_g public.gifts;
begin
  if p_token is null or char_length(p_token) <> 64 then raise exception 'This link is not valid.'; end if;
  select * into v_share from public.list_shares s
   where s.token = p_token and s.revoked_at is null and (s.expires_at is null or s.expires_at > now());
  if not found then raise exception 'This link has expired or was turned off.'; end if;
  if not v_share.can_tick then raise exception 'This link is for looking only.'; end if;
  if private.me() is not distinct from v_share.owner_id then raise exception 'You cannot tick off gifts on your own list.'; end if;
  select * into v_g from public.gifts g where g.id = p_gift and g.owner_id = v_share.owner_id and g.created_by = g.owner_id;
  if not found then raise exception 'That gift is not on this list.'; end if;
  if p_part is null or p_part < 1 or p_part > private.gift_parts(v_g.kind, v_g.more) then raise exception 'That part of the gift does not exist.'; end if;
  if p_on then
    if (select count(*) from public.purchases p where p.share_id = v_share.id and p.bought_at > now() - interval '1 minute') >= 30 then
      raise exception 'Slow down a little and try again in a minute.';
    end if;
    if (select count(*) from public.purchases p where p.share_id = v_share.id) >= 300 then raise exception 'This link has ticked off a lot of gifts. Ask for a new link.'; end if;
    begin
      insert into public.purchases (gift_id, part, share_id) values (p_gift, p_part, v_share.id);
    exception when unique_violation then raise exception 'Someone has already ticked that one off.';
    end;
  else
    delete from public.purchases where gift_id = p_gift and share_id = v_share.id and (v_g.kind = 'or' or part = p_part);       -- only its own ticks
  end if;
end $$;
revoke all on function public.share_tick(text, uuid, int, boolean) from public, anon, authenticated;
grant execute on function public.share_tick(text, uuid, int, boolean) to anon, authenticated;
