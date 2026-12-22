-- =====================================================================
-- 1.2.0 - Kadro = takımın gerçek üyeleri
-- ---------------------------------------------------------------------
--  * İsimle oyuncu yazma kalkıyor. Kadro; kaptan ve davet koduyla
--    katılan üyelerden oluşur (her satır bir hesaba bağlı).
--  * Maç teklifi göndermek ve almak için iki takımda da kaptan dahil
--    en az 7 üye olmalı. Üye 7'nin altına düşerse kabul edilmiş /
--    programlanmış maçlar sürer; yeni teklif gönderilemez ve alınamaz.
--  * Kaleci bul ve maç kadrosu (lineup) aynen kalır; maç kadrosu yine
--    team_players satırlarından seçilir.
-- Eski uygulama sürümlerinin isimle kadro RPC'leri "güncelleyin" der.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. Eski bağlantı kopartan tetikleyici artık gerekmiyor: ayrılan üyenin
--    satırı hesabıyla birlikte pasif olur (istatistikleri ona ait kalır).
-- ---------------------------------------------------------------------
drop trigger if exists trg_team_players_unlink_member on public.team_players;
drop function if exists public.unlink_member_on_player_deactivate();


-- ---------------------------------------------------------------------
-- 1. Yardımcı: kullanıcının takımdaki kadro satırı (yoksa açar)
-- ---------------------------------------------------------------------
create or replace function public._ensure_roster_row(p_team_id uuid, p_user_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_first text;
  v_last  text;
  v_id    uuid;
begin
  select left(coalesce(nullif(btrim(first_name), ''), 'Oyuncu'), 40),
         left(btrim(coalesce(last_name, '')), 40)
    into v_first, v_last
    from public.profiles where id = p_user_id;
  if v_first is null then
    raise exception 'Profil bulunamadi';
  end if;

  select id into v_id from public.team_players
   where team_id = p_team_id and profile_id = p_user_id
   order by is_active desc, created_at
   limit 1;

  if v_id is not null then
    update public.team_players
       set is_active = true, first_name = v_first, last_name = v_last, updated_at = now()
     where id = v_id;
  else
    insert into public.team_players (team_id, first_name, last_name, profile_id)
    values (p_team_id, v_first, v_last, p_user_id)
    returning id into v_id;
  end if;
  return v_id;
end;
$fn$;

revoke all on function public._ensure_roster_row(uuid, uuid) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 2. Mevcut veriyi yeni kurala getir
-- ---------------------------------------------------------------------
do $migrate$
declare
  r record;
begin
  -- Kaptanların kadro satırı
  for r in select t.id as team_id, t.captain_id from public.teams t loop
    perform public._ensure_roster_row(r.team_id, r.captain_id);
  end loop;

  -- Üyelerin kadro satırı (isim seçmeyip "takip eden" üyeler dahil)
  for r in select m.team_id, m.user_id from public.team_members m loop
    update public.team_members
       set player_id = public._ensure_roster_row(r.team_id, r.user_id)
     where team_id = r.team_id and user_id = r.user_id;
  end loop;

  -- Hesaba bağlı olmayan isimler kadrodan çıkar (geçmiş maç kayıtları kalır).
  update public.team_players set is_active = false, updated_at = now()
   where profile_id is null and is_active;
end;
$migrate$;

-- Bir hesap bir takımda tek satır.
create unique index if not exists team_players_team_profile_uniq
  on public.team_players (team_id, profile_id) where profile_id is not null;


-- ---------------------------------------------------------------------
-- 3. Takım kurma: yalnızca ad; kaptan kadroya kendiliğinden girer
-- ---------------------------------------------------------------------
create or replace function public.create_team(p_pitch_id uuid, p_name text)
returns public.teams
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid  uuid := auth.uid();
  v_team public.teams;
begin
  if v_uid is null then
    raise exception 'Takim kurmak icin oturum gerekli';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 3 then
    raise exception 'Takim adi en az 3 karakter olmali';
  end if;

  -- contact_phone trigger ile profildeki numaradan doldurulur.
  insert into public.teams (pitch_id, captain_id, name, contact_phone)
  values (p_pitch_id, v_uid, btrim(p_name), '')
  returning * into v_team;

  perform public._ensure_roster_row(v_team.id, v_uid);
  return v_team;
end;
$fn$;

revoke all on function public.create_team(uuid, text) from public, anon;
grant execute on function public.create_team(uuid, text) to authenticated;

-- Eski sürümlerin isimle kadro kuran / düzenleyen çağrıları.
create or replace function public.create_team_with_roster(p_pitch_id uuid, p_name text, p_players jsonb)
returns public.teams
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  raise exception 'Japon Kale güncellendi. Takım kurmak için uygulamayı mağazadan güncelleyin.'
    using errcode = 'feature_not_supported';
end;
$fn$;

create or replace function public.save_team_roster(p_team_id uuid, p_players jsonb)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  raise exception 'Japon Kale güncellendi. Kadro artık davet koduyla kuruluyor; uygulamayı mağazadan güncelleyin.'
    using errcode = 'feature_not_supported';
end;
$fn$;

create or replace function public.set_my_team_player(p_team_id uuid, p_player_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  raise exception 'Japon Kale güncellendi. Uygulamayı mağazadan güncelleyin.'
    using errcode = 'feature_not_supported';
end;
$fn$;


-- ---------------------------------------------------------------------
-- 4. Katılma / ayrılma kadroyu da günceller
-- ---------------------------------------------------------------------
create or replace function public.preview_team_invite(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid  uuid := auth.uid();
  v_team public.teams;
begin
  if v_uid is null then
    raise exception 'Oturum gerekli' using errcode = 'insufficient_privilege';
  end if;
  select * into v_team from public.teams
   where invite_code = upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'))
     and is_active;
  if v_team.id is null or public.is_hidden_from_me(v_team.captain_id) then
    raise exception 'Davet kodu gecersiz';
  end if;

  return jsonb_build_object(
    'team_id',     v_team.id,
    'team_name',   v_team.name,
    'pitch_name',  (select name from public.pitches where id = v_team.pitch_id),
    'captain_name', (select public._short_name(first_name, last_name)
                       from public.profiles where id = v_team.captain_id),
    'is_captain',  v_team.captain_id = v_uid,
    'is_member',   public.is_team_member(v_team.id, v_uid),
    'roster_size', public.team_roster_size(v_team.id),
    'roster', coalesce((
       select jsonb_agg(jsonb_build_object(
                'id', tp.id, 'display_name', tp.display_name, 'claimed', true)
              order by tp.created_at)
         from public.team_players tp
        where tp.team_id = v_team.id and tp.is_active), '[]'::jsonb)
  );
end;
$fn$;

-- p_player_id / p_add_me eski sürümler için duruyor, artık kullanılmıyor:
-- katılan herkes profil adıyla kadroya girer.
create or replace function public.join_team(
  p_code      text,
  p_player_id uuid default null,
  p_add_me    boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid    uuid := auth.uid();
  v_team   public.teams;
  v_me     public.profiles;
  v_player uuid;
begin
  if v_uid is null then
    raise exception 'Oturum gerekli' using errcode = 'insufficient_privilege';
  end if;
  select * into v_team from public.teams
   where invite_code = upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'))
     and is_active
   for update;
  if v_team.id is null or public.is_hidden_from_me(v_team.captain_id) then
    raise exception 'Davet kodu gecersiz';
  end if;
  if v_team.captain_id = v_uid then
    raise exception 'Bu takimin zaten kaptanisin';
  end if;
  if public.is_team_member(v_team.id, v_uid) then
    raise exception 'Zaten bu takimin uyesisin';
  end if;
  if public.team_roster_size(v_team.id) >= 30 then
    raise exception 'Takim kadrosu dolu (en fazla 30 kisi)' using errcode = 'check_violation';
  end if;

  select * into v_me from public.profiles where id = v_uid;
  if btrim(coalesce(v_me.first_name, '')) = '' then
    raise exception 'Takima katilmak icin profilinde adin olmali';
  end if;

  v_player := public._ensure_roster_row(v_team.id, v_uid);
  insert into public.team_members (team_id, user_id, player_id)
  values (v_team.id, v_uid, v_player);

  perform public.create_notification(
    v_team.captain_id, 'generic', 'Takımına yeni üye',
    format('%s, %s takımına katıldı. Kadro: %s/7',
           public._short_name(v_me.first_name, v_me.last_name), v_team.name,
           least(public.team_roster_size(v_team.id), 7)),
    null, v_team.id, jsonb_build_object('action', 'member_joined'));

  return v_team.id;
end;
$fn$;

create or replace function public._drop_member(p_team_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  -- Kadro satırı pasif olur; geçmiş gol/asistler hesabında kalır.
  update public.team_players set is_active = false, updated_at = now()
   where team_id = p_team_id and profile_id = p_user_id;
  delete from public.team_members where team_id = p_team_id and user_id = p_user_id;
end;
$fn$;

revoke all on function public._drop_member(uuid, uuid) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 5. Profil adı değişince kadrodaki ad da değişir
-- ---------------------------------------------------------------------
create or replace function public.sync_roster_names()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  if new.first_name is distinct from old.first_name
     or new.last_name is distinct from old.last_name then
    update public.team_players
       set first_name = left(coalesce(nullif(btrim(new.first_name), ''), 'Oyuncu'), 40),
           last_name  = left(btrim(coalesce(new.last_name, '')), 40),
           updated_at = now()
     where profile_id = new.id;
  end if;
  return new;
end;
$fn$;

revoke all on function public.sync_roster_names() from public, anon, authenticated;

drop trigger if exists trg_profiles_sync_roster_names on public.profiles;
create trigger trg_profiles_sync_roster_names
  after update of first_name, last_name on public.profiles
  for each row execute function public.sync_roster_names();


-- ---------------------------------------------------------------------
-- 6. Teklif kuralı: iki takımda da en az 7 üye
-- ---------------------------------------------------------------------
create or replace function public.enforce_roster_minimum()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  if tg_op = 'INSERT' then
    if public.team_roster_size(new.challenger_team_id) < 7 then
      raise exception 'Mac teklifi icin takiminda en az 7 uye olmali'
        using errcode = 'check_violation';
    end if;
    if public.team_roster_size(new.opponent_team_id) < 7 then
      raise exception 'Rakip takimin kadrosu henuz 7 uyeye ulasmadi'
        using errcode = 'check_violation';
    end if;
  elsif old.status = 'pending' and new.status = 'accepted' then
    if public.team_roster_size(new.opponent_team_id) < 7 then
      raise exception 'Teklifi kabul etmek icin takiminda en az 7 uye olmali'
        using errcode = 'check_violation';
    end if;
    if public.team_roster_size(new.challenger_team_id) < 7 then
      raise exception 'Rakip takimin kadrosu 7 uyenin altina dustu'
        using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$fn$;


-- ---------------------------------------------------------------------
-- 7. Listelerde kadro sayısı (rozet: "Kadro 4/7")
-- ---------------------------------------------------------------------
create or replace view public.teams_with_stats
with (security_invoker = true) as
  select t.id, t.pitch_id, t.captain_id, t.name, t.logo_url, t.description,
         t.wins, t.draws, t.losses, t.is_active, t.created_at, t.updated_at,
         (t.wins + t.draws + t.losses) as played,
         (t.wins * 3 + t.draws)        as points,
         case when (t.wins + t.draws + t.losses) = 0 then 0
              else round(t.wins::numeric * 100 / (t.wins + t.draws + t.losses), 1)
         end                           as win_rate,
         public.team_roster_size(t.id) as roster_size
  from public.teams t
  where not public.is_hidden_from_me(t.captain_id);

revoke all on public.teams_with_stats from anon, authenticated;
grant select on public.teams_with_stats to authenticated;

notify pgrst, 'reload schema';
