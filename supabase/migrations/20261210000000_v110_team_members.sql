-- =====================================================================
-- 1.1.0 - Takım üyeliği
-- ---------------------------------------------------------------------
--  * Kaptan bir davet kodu paylaşır; arkadaşları kodla takıma üye olur.
--  * Üye, kadrodaki kendi ismini seçer (isim hesabına bağlanır) ya da
--    kendini kadroya ekletir. İsimle yazılmış oyuncular aynen kalır.
--  * Üyelere de bildirim gider: maç programlandı, bir gün önce ve 2 saat
--    kala hatırlatma, maç iptal edildi, sonuç kesinleşti.
--  * Karar gerektiren işler (teklif, skor, onay) yine yalnızca kaptanın.
-- Üye tablosuna istemciden doğrudan erişim yok; her şey RPC ile.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Tablolar
-- ---------------------------------------------------------------------
create table if not exists public.team_members (
  team_id   uuid        not null references public.teams (id) on delete cascade,
  user_id   uuid        not null references public.profiles (id) on delete cascade,
  -- Kadroda bu üyeye bağlanan isim (yoksa null: sadece takip ediyor).
  player_id uuid        references public.team_players (id) on delete set null,
  joined_at timestamptz not null default now(),
  primary key (team_id, user_id)
);

create unique index if not exists team_members_player_uniq
  on public.team_members (player_id) where player_id is not null;
create index if not exists team_members_user_idx on public.team_members (user_id);

alter table public.team_members enable row level security;
revoke all on public.team_members from anon, authenticated;

-- Davet kodu: yalnızca kaptan görür (teams kolonları zaten tek tek açılmış,
-- bu kolon açılmıyor).
alter table public.teams add column if not exists invite_code text;
create unique index if not exists teams_invite_code_uniq
  on public.teams (invite_code) where invite_code is not null;

-- Takım bildirimleri tercihi (Ayarlar > Bildirimler).
alter table public.profiles
  add column if not exists notify_team boolean not null default true;


-- ---------------------------------------------------------------------
-- 2. Yardımcılar
-- ---------------------------------------------------------------------
create or replace function public.is_team_member(p_team_id uuid, p_user_id uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
set row_security = off
as $fn$
  select exists (select 1 from public.team_members
                  where team_id = p_team_id and user_id = p_user_id);
$fn$;

revoke all on function public.is_team_member(uuid, uuid) from public, anon;
grant execute on function public.is_team_member(uuid, uuid) to authenticated;

-- 8 karakterlik, karıştırılmayan harf/rakamlardan kod (0/O, 1/I/L yok).
create or replace function public._new_invite_code()
returns text
language plpgsql
volatile
set search_path = public, pg_temp
as $fn$
declare
  v_chars text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code  text;
begin
  loop
    v_code := '';
    for i in 1..8 loop
      v_code := v_code || substr(v_chars, 1 + floor(random() * length(v_chars))::int, 1);
    end loop;
    exit when not exists (select 1 from public.teams where invite_code = v_code);
  end loop;
  return v_code;
end;
$fn$;

revoke all on function public._new_invite_code() from public, anon, authenticated;

-- Profil adından "Ahmet Y." biçimi.
create or replace function public._short_name(p_first text, p_last text)
returns text
language sql
immutable
as $fn$
  select btrim(coalesce(p_first, '')) ||
         case when btrim(coalesce(p_last, '')) = '' then ''
              else ' ' || upper(left(btrim(p_last), 1)) || '.' end;
$fn$;


-- ---------------------------------------------------------------------
-- 3. Davet kodu (kaptan)
-- ---------------------------------------------------------------------
create or replace function public.get_team_invite_code(p_team_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_code text;
begin
  if not public.is_team_captain(p_team_id) then
    raise exception 'Davet kodunu yalnizca takimin kaptani gorebilir'
      using errcode = 'insufficient_privilege';
  end if;
  select invite_code into v_code from public.teams where id = p_team_id;
  if v_code is null then
    v_code := public._new_invite_code();
    update public.teams set invite_code = v_code where id = p_team_id;
  end if;
  return v_code;
end;
$fn$;

-- Kod istenmeyen yerlere yayıldıysa yenisi: eski kod artık çalışmaz.
create or replace function public.reset_team_invite_code(p_team_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_code text;
begin
  if not public.is_team_captain(p_team_id) then
    raise exception 'Davet kodunu yalnizca takimin kaptani yenileyebilir'
      using errcode = 'insufficient_privilege';
  end if;
  v_code := public._new_invite_code();
  update public.teams set invite_code = v_code where id = p_team_id;
  return v_code;
end;
$fn$;


-- ---------------------------------------------------------------------
-- 4. Katılım
-- ---------------------------------------------------------------------
-- Kodu girince önce takım ve kadro gösterilir (hangi isim sensin?).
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
  if v_team.id is null then
    raise exception 'Davet kodu gecersiz';
  end if;

  return jsonb_build_object(
    'team_id',   v_team.id,
    'team_name', v_team.name,
    'pitch_name', (select name from public.pitches where id = v_team.pitch_id),
    'captain_name', (select public._short_name(first_name, last_name)
                       from public.profiles where id = v_team.captain_id),
    'is_captain', v_team.captain_id = v_uid,
    'is_member',  public.is_team_member(v_team.id, v_uid),
    'roster', coalesce((
       select jsonb_agg(jsonb_build_object(
                'id', tp.id,
                'display_name', tp.display_name,
                'claimed', exists (select 1 from public.team_members m where m.player_id = tp.id))
              order by tp.first_name, tp.last_name)
         from public.team_players tp
        where tp.team_id = v_team.id and tp.is_active), '[]'::jsonb)
  );
end;
$fn$;

-- Takıma katıl. p_player_id: kadrodaki ismi seç; p_add_me: kadroya
-- profil adınla ekle; ikisi de yoksa sadece üye olur (takip eder).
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
  if v_team.id is null then
    raise exception 'Davet kodu gecersiz';
  end if;
  if v_team.captain_id = v_uid then
    raise exception 'Bu takimin zaten kaptanisin';
  end if;
  if public.is_team_member(v_team.id, v_uid) then
    raise exception 'Zaten bu takimin uyesisin';
  end if;
  if public.is_hidden_from_me(v_team.captain_id) then
    raise exception 'Davet kodu gecersiz';
  end if;
  if (select count(*) from public.team_members where team_id = v_team.id) >= 40 then
    raise exception 'Takim uye sinirina ulasti' using errcode = 'check_violation';
  end if;

  select * into v_me from public.profiles where id = v_uid;

  if p_player_id is not null then
    if not exists (select 1 from public.team_players
                    where id = p_player_id and team_id = v_team.id and is_active) then
      raise exception 'Secilen oyuncu bu takimin kadrosunda yok';
    end if;
    if exists (select 1 from public.team_members where player_id = p_player_id) then
      raise exception 'Bu isim baska bir uyeye bagli';
    end if;
    v_player := p_player_id;
  elsif coalesce(p_add_me, false) then
    if btrim(coalesce(v_me.first_name, '')) = '' then
      raise exception 'Kadroya eklenmek icin profilinde adin olmali';
    end if;
    if public.team_roster_size(v_team.id) >= 30 then
      raise exception 'Kadro dolu, kendini ekleyemezsin' using errcode = 'check_violation';
    end if;
    insert into public.team_players (team_id, first_name, last_name, profile_id)
    values (v_team.id, left(btrim(v_me.first_name), 40), left(btrim(coalesce(v_me.last_name, '')), 40), v_uid)
    returning id into v_player;
  end if;

  insert into public.team_members (team_id, user_id, player_id)
  values (v_team.id, v_uid, v_player);

  if v_player is not null then
    update public.team_players set profile_id = v_uid, updated_at = now() where id = v_player;
  end if;

  perform public.create_notification(
    v_team.captain_id, 'generic', 'Takımına yeni üye',
    format('%s, %s takımına katıldı.', public._short_name(v_me.first_name, v_me.last_name), v_team.name),
    null, v_team.id, jsonb_build_object('action', 'member_joined'));

  return v_team.id;
end;
$fn$;

-- Üye kadrodaki ismini sonradan değiştirebilir ya da bağlantıyı kaldırabilir.
create or replace function public.set_my_team_player(p_team_id uuid, p_player_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_uid uuid := auth.uid();
begin
  if not public.is_team_member(p_team_id, v_uid) then
    raise exception 'Bu takimin uyesi degilsin' using errcode = 'insufficient_privilege';
  end if;
  if p_player_id is not null then
    if not exists (select 1 from public.team_players
                    where id = p_player_id and team_id = p_team_id and is_active) then
      raise exception 'Secilen oyuncu bu takimin kadrosunda yok';
    end if;
    if exists (select 1 from public.team_members
                where player_id = p_player_id and user_id <> v_uid) then
      raise exception 'Bu isim baska bir uyeye bagli';
    end if;
  end if;

  update public.team_players set profile_id = null, updated_at = now()
   where team_id = p_team_id and profile_id = v_uid;
  update public.team_members set player_id = p_player_id
   where team_id = p_team_id and user_id = v_uid;
  if p_player_id is not null then
    update public.team_players set profile_id = v_uid, updated_at = now() where id = p_player_id;
  end if;
end;
$fn$;


-- ---------------------------------------------------------------------
-- 5. Ayrılma / çıkarma
-- ---------------------------------------------------------------------
create or replace function public._drop_member(p_team_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  -- Kadrodaki isim ve istatistikleri kalır; sadece hesap bağlantısı kopar.
  update public.team_players set profile_id = null, updated_at = now()
   where team_id = p_team_id and profile_id = p_user_id;
  delete from public.team_members where team_id = p_team_id and user_id = p_user_id;
end;
$fn$;

revoke all on function public._drop_member(uuid, uuid) from public, anon, authenticated;

create or replace function public.leave_team(p_team_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  if not public.is_team_member(p_team_id) then
    raise exception 'Bu takimin uyesi degilsin';
  end if;
  perform public._drop_member(p_team_id, auth.uid());
end;
$fn$;

create or replace function public.remove_team_member(p_team_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  if not public.is_team_captain(p_team_id) then
    raise exception 'Uyeleri yalnizca takimin kaptani cikarabilir'
      using errcode = 'insufficient_privilege';
  end if;
  perform public._drop_member(p_team_id, p_user_id);
end;
$fn$;


-- Kaptan kadrodan bir ismi çıkarırsa (pasif yaparsa) o isme bağlı üye
-- takımda kalır, sadece isim bağlantısı kalkar.
create or replace function public.unlink_member_on_player_deactivate()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  if old.is_active and not new.is_active then
    update public.team_members set player_id = null where player_id = new.id;
    new.profile_id := null;
  end if;
  return new;
end;
$fn$;

revoke all on function public.unlink_member_on_player_deactivate() from public, anon, authenticated;

drop trigger if exists trg_team_players_unlink_member on public.team_players;
create trigger trg_team_players_unlink_member
  before update of is_active on public.team_players
  for each row execute function public.unlink_member_on_player_deactivate();


-- ---------------------------------------------------------------------
-- 6. Okuma
-- ---------------------------------------------------------------------
-- Takımın kaptanı ve üyeleri (yalnızca kaptan ve üyeler görebilir).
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
    select p.id, public._short_name(p.first_name, p.last_name), p.avatar_url,
           'captain'::text, null::uuid, t.created_at, p.id = v_uid
      from public.teams t join public.profiles p on p.id = t.captain_id
     where t.id = p_team_id
    union all
    select p.id, public._short_name(p.first_name, p.last_name), p.avatar_url,
           'member'::text, m.player_id, m.joined_at, p.id = v_uid
      from public.team_members m join public.profiles p on p.id = m.user_id
     where m.team_id = p_team_id
    order by 4, 6;
end;
$fn$;

-- Üyesi olduğum takımların id'leri (kaptanı olduklarım hariç).
create or replace function public.get_my_member_team_ids()
returns setof uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $fn$
  select team_id from public.team_members where user_id = auth.uid();
$fn$;

create or replace function public.set_team_notifications(p_enabled boolean)
returns void
language sql
security definer
set search_path = public, pg_temp
as $fn$
  update public.profiles set notify_team = coalesce(p_enabled, true) where id = auth.uid();
$fn$;

do $grants$
declare
  f text;
begin
  foreach f in array array[
    'public.get_team_invite_code(uuid)',
    'public.reset_team_invite_code(uuid)',
    'public.preview_team_invite(text)',
    'public.join_team(text, uuid, boolean)',
    'public.set_my_team_player(uuid, uuid)',
    'public.leave_team(uuid)',
    'public.remove_team_member(uuid, uuid)',
    'public.get_team_members(uuid)',
    'public.get_my_member_team_ids()',
    'public.set_team_notifications(boolean)'
  ] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$grants$;


-- ---------------------------------------------------------------------
-- 7. Üyelere maç bildirimleri
-- ---------------------------------------------------------------------
-- İki takımın üyelerine (kaptanlar hariç; onlara zaten ayrı bildirim
-- gidiyor) aynı bildirimi gönderir. Takım bildirimlerini kapatan atlanır.
create or replace function public.notify_match_members(
  p_match public.matches,
  p_type  public.notification_type,
  p_title text,
  p_body  text,
  p_data  jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  r record;
begin
  for r in
    select distinct on (m.user_id) m.user_id, m.team_id
      from public.team_members m
      join public.profiles p on p.id = m.user_id
     where m.team_id in (p_match.challenger_team_id, p_match.opponent_team_id)
       and p.notify_team
       and m.user_id is distinct from public.team_captain_id(p_match.challenger_team_id)
       and m.user_id is distinct from public.team_captain_id(p_match.opponent_team_id)
     order by m.user_id, m.joined_at
  loop
    perform public.create_notification(
      r.user_id, p_type, p_title, p_body, p_match.id, r.team_id,
      coalesce(p_data, '{}'::jsonb) || jsonb_build_object('audience', 'member'));
  end loop;
end;
$fn$;

revoke all on function public.notify_match_members(public.matches, public.notification_type, text, text, jsonb)
  from public, anon, authenticated;

-- Mevcut fonksiyonlara dokunmadan: maç satırındaki değişikliklere bakar.
--  * durum 'scheduled' oldu            -> "Maçın programlandı"
--  * planlanmış maç iptal edildi       -> "Maç iptal edildi"
--  * hatırlatma bayrağı set edildi     -> gün / 2 saat hatırlatması
--  * sonuç onaylandı ('confirmed')     -> "Maç sonucu kesinleşti"
create or replace function public.notify_match_members_on_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_ch    text;
  v_op    text;
  v_pitch text;
  v_local timestamp;
  v_when  text;
  v_place text;
begin
  select name into v_ch from public.teams where id = new.challenger_team_id;
  select name into v_op from public.teams where id = new.opponent_team_id;
  select name into v_pitch from public.pitches where id = new.pitch_id;
  v_place := coalesce(', ' || v_pitch, '');
  v_local := new.match_date at time zone 'Europe/Istanbul';

  -- Maç programlandı
  if new.status = 'scheduled' and old.status is distinct from 'scheduled' then
    perform public.notify_match_members(new, 'match_scheduled',
      'Maçın programlandı ⚽',
      format('%s - %s · %s%s', v_ch, v_op, to_char(v_local, 'DD.MM.YYYY HH24:MI'), v_place),
      jsonb_build_object('action', 'member_scheduled'));
  end if;

  -- Planlanmış maç iptal edildi
  if new.status in ('cancelled', 'auto_cancelled') and old.status = 'scheduled' then
    perform public.notify_match_members(new, 'match_cancelled',
      'Maç iptal edildi',
      format('%s - %s maçı iptal edildi.', v_ch, v_op),
      jsonb_build_object('action', 'member_cancelled'));
  end if;

  -- Hatırlatmalar (send_match_reminders bayrakları set ettiğinde)
  if new.status = 'scheduled' and new.match_date is not null then
    if new.reminder_2h_sent_at is not null and old.reminder_2h_sent_at is null then
      perform public.notify_match_members(new, 'match_scheduled',
        'Maçın yaklaşıyor ⚽',
        format('%s - %s maçı bugün saat %s%s. Hazır mısın?',
               v_ch, v_op, to_char(v_local, 'HH24:MI'), v_place),
        jsonb_build_object('action', 'match_reminder', 'reminder', '2h'));
    elsif new.reminder_day_sent_at is not null and old.reminder_day_sent_at is null then
      v_when := case when v_local::date = (now() at time zone 'Europe/Istanbul')::date
                     then 'bugün' else 'yarın' end;
      perform public.notify_match_members(new, 'match_scheduled',
        'Maç hatırlatması',
        format('%s - %s maçı %s saat %s%s.', v_ch, v_op, v_when, to_char(v_local, 'HH24:MI'), v_place),
        jsonb_build_object('action', 'match_reminder', 'reminder', 'day'));
    end if;
  end if;

  -- Sonuç kesinleşti
  if new.status = 'completed' and new.result_status = 'confirmed'
     and old.result_status is distinct from 'confirmed' then
    perform public.notify_match_members(new, 'match_completed',
      'Maç sonucu kesinleşti',
      case when new.challenger_score is not null and new.opponent_score is not null
           then format('%s %s - %s %s. Gol ve asistler istatistiklere işlendi.',
                       v_ch, new.challenger_score, new.opponent_score, v_op)
           else format('%s - %s maçının sonucu istatistiklere işlendi.', v_ch, v_op) end,
      jsonb_build_object('action', 'member_result'));
  end if;

  return new;
end;
$fn$;

drop trigger if exists trg_match_member_notify on public.matches;
revoke all on function public.notify_match_members_on_change() from public, anon, authenticated;

create trigger trg_match_member_notify
  after update on public.matches
  for each row execute function public.notify_match_members_on_change();

notify pgrst, 'reload schema';
