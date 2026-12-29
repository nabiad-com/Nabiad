-- Synthetic disposable Supabase only. Deliberately minimal existing COO profile contract.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade, email text, name text, role text not null, active boolean not null default true
);
alter table public.profiles enable row level security;
revoke all on public.profiles from public, anon, authenticated;
grant select,insert,update,delete on public.profiles to service_role;
