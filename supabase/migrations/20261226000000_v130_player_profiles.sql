-- =====================================================================
-- 1.3.0 — Oyuncu profilleri
--
-- Kadroda artık herkes gerçek üye olduğu için isme dokununca profil açılır.
-- Giriş yapmış herkes görür: profil fotoğrafı, "Ad S.", toplam maç/gol/asist,
-- oynadığı takımlar. Telefon, e-posta, yaş ve tam soyad DÖNMEZ (kaleci ilanı
-- verenlerin ilan bilgisi eskisi gibi goalkeeper_profiles'tan okunur).
-- Engelleyen/engellenen ve askıya alınan kişinin fotoğrafı ve profili gizli.
--
-- Eski uygulama sürümlerini etkilemez; yayından önce çalıştırılabilir.
-- Tekrar çalıştırmak zararsızdır.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Takım kadrosu: fotoğraf ve kullanıcı bağıyla
-- ---------------------------------------------------------------------
create or replace function public.get_team_roster(p_team_id uuid)
returns table (
  player_id    uuid,
  team_id      uuid,
  user_id      uuid,        -- gizliyse null: profili açılamaz
  display_name text,
  avatar_url   text,
  appearances  int,
  goals        int,
  assists      int
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  if auth.uid() is null then
    raise exception 'Oturum gerekli' using errcode = 'insufficient_privilege';
  end if;
  return query
    select s.player_id, s.team_id,
           case when h.hidden then null else p.id end,
           s.display_name,
           case when h.hidden then null else p.avatar_url end,
           s.appearances, s.goals, s.assists
      from public.team_player_stats s
      join public.team_players tp on tp.id = s.player_id
      left join public.profiles p on p.id = tp.profile_id
      cross join lateral (select public.is_hidden_from_me(p.id) as hidden) h
     where s.team_id = p_team_id and s.is_active
     order by s.display_name, s.player_id;
end;
$fn$;


-- ---------------------------------------------------------------------
-- 2. Saha gol / asist krallığı: fotoğraflı
-- ---------------------------------------------------------------------
create or replace function public.get_pitch_leaders(
  p_pitch_id   uuid,
  p_by_assists boolean default false,
  p_limit      int     default 10
)
returns table (
  player_id    uuid,
  user_id      uuid,
  display_name text,
  avatar_url   text,
  team_id      uuid,
  team_name    text,
  appearances  int,
  goals        int,
  assists      int
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  if auth.uid() is null then
    raise exception 'Oturum gerekli' using errcode = 'insufficient_privilege';
  end if;
  return query
    select s.player_id,
           case when h.hidden then null else p.id end,
           s.display_name,
           case when h.hidden then null else p.avatar_url end,
           s.team_id, s.team_name, s.appearances, s.goals, s.assists
      from public.pitch_player_stats s
      join public.team_players tp on tp.id = s.player_id
      left join public.profiles p on p.id = tp.profile_id
      cross join lateral (select public.is_hidden_from_me(p.id) as hidden) h
     where s.pitch_id = p_pitch_id
       and (case when p_by_assists then s.assists else s.goals end) > 0
     order by (case when p_by_assists then s.assists else s.goals end) desc,
              s.appearances, s.display_name, s.player_id
     limit least(greatest(coalesce(p_limit, 10), 1), 50);
end;
$fn$;


-- ---------------------------------------------------------------------
-- 3. Oyuncu profili
--    Kullanıcı id'siyle ya da kadro satırının id'siyle (maç kadrosu) açılır.
--    Gizli, silinmiş ya da hesaba bağlı olmayan oyuncu için null döner.
-- ---------------------------------------------------------------------
create or replace function public.get_player_profile(
  p_user_id   uuid default null,
  p_player_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid     uuid := auth.uid();
  v_user    uuid := p_user_id;
  v_profile public.profiles;
begin
  if v_uid is null then
    raise exception 'Oturum gerekli' using errcode = 'insufficient_privilege';
  end if;
  if v_user is null then
    select profile_id into v_user from public.team_players where id = p_player_id;
  end if;
  if v_user is null or public.is_hidden_from_me(v_user) then
    return null;
  end if;
  select * into v_profile from public.profiles where id = v_user;
  if v_profile.id is null then
    return null;
  end if;

  return jsonb_build_object(
    'user_id',      v_profile.id,
    'display_name', public._short_name(v_profile.first_name, v_profile.last_name),
    'avatar_url',   v_profile.avatar_url,
    'is_me',        v_profile.id = v_uid,
    -- Ayrıldığı takımlardaki maçları da toplama girer.
    'totals', (
      select jsonb_build_object(
               'appearances', coalesce(sum(s.appearances), 0),
               'goals',       coalesce(sum(s.goals), 0),
               'assists',     coalesce(sum(s.assists), 0))
        from public.team_players tp
        join public.team_player_stats s on s.player_id = tp.id
       where tp.profile_id = v_profile.id),
    'teams', coalesce((
      select jsonb_agg(jsonb_build_object(
               'team_id',     t.id,
               'team_name',   t.name,
               'pitch_name',  pi.name,
               'is_captain',  t.captain_id = v_profile.id,
               'appearances', s.appearances,
               'goals',       s.goals,
               'assists',     s.assists)
             order by (t.captain_id = v_profile.id) desc, t.name)
        from public.team_players tp
        join public.team_player_stats s on s.player_id = tp.id
        join public.teams t    on t.id = tp.team_id
        join public.pitches pi on pi.id = t.pitch_id
       where tp.profile_id = v_profile.id
         and tp.is_active and t.is_active
         and not public.is_hidden_from_me(t.captain_id)), '[]'::jsonb)
  );
end;
$fn$;


-- ---------------------------------------------------------------------
-- 4. Takım üyeleri: kaptanın kadro satırı da döner, gizli kişinin
--    fotoğrafı dönmez. (Kolonlar aynı; eski sürümler etkilenmez.)
-- ---------------------------------------------------------------------
create or replace function public.get_team_members(p_team_id uuid)
returns table (
  user_id      uuid,
  display_name text,
  avatar_url   text,
  role         text,        -- 'captain' | 'member'
  player_id    uuid,
  joined_at    timestamptz,
  is_me        boolean
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid uuid := auth.uid();
begin
  if not (public.is_team_captain(p_team_id, v_uid) or public.is_team_member(p_team_id, v_uid)) then
    raise exception 'Bu takimin uyelerini yalnizca takim gorebilir'
      using errcode = 'insufficient_privilege';
  end if;

  return query
    select p.id, public._short_name(p.first_name, p.last_name),
           case when public.is_hidden_from_me(p.id) then null else p.avatar_url end,
           'captain'::text,
           (select tp.id from public.team_players tp
             where tp.team_id = t.id and tp.profile_id = p.id and tp.is_active limit 1),
           t.created_at, p.id = v_uid
      from public.teams t join public.profiles p on p.id = t.captain_id
     where t.id = p_team_id
    union all
    select p.id, public._short_name(p.first_name, p.last_name),
           case when public.is_hidden_from_me(p.id) then null else p.avatar_url end,
           'member'::text, m.player_id, m.joined_at, p.id = v_uid
      from public.team_members m join public.profiles p on p.id = m.user_id
     where m.team_id = p_team_id
    order by 4, 6;
end;
$fn$;


-- ---------------------------------------------------------------------
-- 5. Hesabını silen üye kadroda kalmasın
--    (1.2.0'da satırı aktif kalıyor, 7 kişi sayımına giriyordu.)
--    Oynadığı maçların skoru ve kadro sayısı bozulmasın diye satırlar
--    silinmez; adı "Eski oyuncu" olur.
-- ---------------------------------------------------------------------
create or replace function public.drop_roster_on_profile_delete()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_prev text := coalesce(current_setting('app.bypass_guards', true), 'off');
begin
  -- Askıya alınmış hesap da kendini silebilmeli.
  perform set_config('app.bypass_guards', 'on', true);
  update public.match_lineups
     set first_name = 'Eski oyuncu', last_name = ''
   where player_id in (select id from public.team_players where profile_id = old.id);
  update public.team_players
     set is_active = false, first_name = 'Eski oyuncu', last_name = '', updated_at = now()
   where profile_id = old.id;
  perform set_config('app.bypass_guards', v_prev, true);
  return old;
end;
$fn$;
revoke all on function public.drop_roster_on_profile_delete() from public, anon, authenticated;

drop trigger if exists trg_profiles_drop_roster on public.profiles;
create trigger trg_profiles_drop_roster
  before delete on public.profiles
  for each row execute function public.drop_roster_on_profile_delete();

update public.team_players
   set is_active = false, updated_at = now()
 where profile_id is null and is_active;


-- ---------------------------------------------------------------------
-- 6. Oyuncu profilinden rapor: reports.context = 'player'
-- ---------------------------------------------------------------------
alter table public.reports drop constraint if exists reports_context_check;
alter table public.reports add constraint reports_context_check
  check (context in ('goalkeeper', 'team', 'match', 'player'));


-- ---------------------------------------------------------------------
-- 7. Yetkiler
-- ---------------------------------------------------------------------
revoke all on function public.get_team_roster(uuid) from public, anon;
revoke all on function public.get_pitch_leaders(uuid, boolean, int) from public, anon;
revoke all on function public.get_player_profile(uuid, uuid) from public, anon;
revoke all on function public.get_team_members(uuid) from public, anon;
grant execute on function public.get_team_roster(uuid) to authenticated;
grant execute on function public.get_pitch_leaders(uuid, boolean, int) to authenticated;
grant execute on function public.get_player_profile(uuid, uuid) to authenticated;
grant execute on function public.get_team_members(uuid) to authenticated;

notify pgrst, 'reload schema';
