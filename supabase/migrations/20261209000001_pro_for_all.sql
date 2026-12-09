-- Global switch: while 'pro_for_all' = 'true', every user gets Pro limits (alpha / test phase).
-- Turn off when the app goes public:
--   update public.app_settings set value = 'false' where key = 'pro_for_all';
create table if not exists public.app_settings (
  key text primary key,
  value text not null
);
alter table public.app_settings enable row level security;  -- no policies: only security-definer functions read it
insert into public.app_settings (key, value) values ('pro_for_all', 'true') on conflict (key) do nothing;

create or replace function public.plan_of(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from app_settings a where a.key = 'pro_for_all' and a.value = 'true') then 'pro'
    when exists (select 1 from subscriptions s where s.user_id = p_user and s.entitlement_active
                 and (s.current_period_end is null or s.current_period_end > now())) then 'pro'
    when exists (select 1 from profiles p where p.id = p_user
                 and (p.is_admin or p.account_type = 'manufacturer' or p.creator_status = 'verified')) then 'pro'
    else 'free'
  end;
$$;
