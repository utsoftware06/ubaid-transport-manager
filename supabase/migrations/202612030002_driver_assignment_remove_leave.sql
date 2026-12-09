begin;

do $$
begin
  if to_regclass('public.driver_vehicle_assignments') is null
     or to_regclass('public.drivers') is null then
    raise exception 'Driver assignment foundation must be installed first';
  end if;
  if to_regclass('public.driver_leave_history') is not null
     or to_regclass('public.driver_leave_status') is not null then
    raise exception 'Driver leave tables already exist; inspect the deployed leave-history contract';
  end if;
  if to_regprocedure('public.current_user_adda_id()') is null
     or to_regprocedure('public.current_user_role()') is null
     or to_regprocedure('public.is_super_admin()') is null then
    raise exception 'Required Driver tenant authorization helpers are missing';
  end if;
  if to_regprocedure('public.manage_driver_assignment_action(uuid,text,date,text,text)') is not null then
    raise exception 'Driver assignment action RPC already exists; review the deployed contract';
  end if;
  if to_regprocedure('public.ut_prevent_driver_assignment_while_on_leave()') is not null then
    raise exception 'Driver assignment leave guard already exists; review the deployed contract';
  end if;
end $$;

alter table public.driver_vehicle_assignments
  add column closure_action text,
  add column closure_effective_date date,
  add column closure_actor_id uuid references auth.users(id) on delete restrict;

alter table public.driver_vehicle_assignments
  add constraint driver_vehicle_assignments_closure_action_check
  check (
    (closure_action is null and closure_effective_date is null and closure_actor_id is null)
    or (
      closure_action in ('removed', 'on_leave')
      and closure_effective_date is not null
      and closure_actor_id is not null
      and nullif(pg_catalog.btrim(shift_reason), '') is not null
      and nullif(pg_catalog.btrim(remarks), '') is not null
      and closure_effective_date > start_date
      and end_date = closure_effective_date - 1
    )
  );

create table public.driver_leave_history (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null,
  adda_id uuid not null,
  source_assignment_id uuid not null unique
    references public.driver_vehicle_assignments(id) on update no action on delete restrict,
  on_leave_since date not null,
  reason text not null check (pg_catalog.btrim(reason) <> ''),
  remarks text not null check (pg_catalog.btrim(remarks) <> ''),
  created_by uuid not null references auth.users(id) on update no action on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  available_on date,
  available_by uuid references auth.users(id) on update no action on delete restrict,
  constraint driver_leave_history_return_check check (
    (available_on is null and available_by is null)
    or (available_on is not null and available_by is not null and available_on >= on_leave_since)
  ),
  constraint driver_leave_history_driver_adda_fkey
    foreign key (driver_id, adda_id) references public.drivers(id, adda_id)
    on update no action on delete restrict
);

create unique index driver_leave_history_one_active_uidx
  on public.driver_leave_history(driver_id) where available_on is null;
create index driver_leave_history_adda_idx on public.driver_leave_history(adda_id, on_leave_since);

alter table public.driver_leave_history enable row level security;
revoke all on table public.driver_leave_history from public, anon, authenticated;
grant select on table public.driver_leave_history to authenticated;
grant all on table public.driver_leave_history to service_role;
create policy driver_leave_history_select on public.driver_leave_history
  for select to authenticated using (
    (select public.is_super_admin())
    or adda_id = (select public.current_user_adda_id())
  );

create function public.ut_prevent_driver_assignment_while_on_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.driver_leave_history leave_history
    where leave_history.driver_id = new.driver_id
      and leave_history.adda_id = new.adda_id
      and new.start_date <= coalesce(leave_history.available_on, 'infinity'::date)
      and leave_history.on_leave_since <= coalesce(new.end_date, 'infinity'::date)
  ) then
    raise exception using errcode = '23514', message = 'Assignment period overlaps a Driver leave period';
  end if;
  return new;
end;
$$;
alter function public.ut_prevent_driver_assignment_while_on_leave() owner to postgres;
revoke all on function public.ut_prevent_driver_assignment_while_on_leave() from public, anon, authenticated, service_role;
create trigger driver_vehicle_assignments_block_on_leave
  before insert or update on public.driver_vehicle_assignments
  for each row execute function public.ut_prevent_driver_assignment_while_on_leave();

create function public.manage_driver_assignment_action(
  p_driver_id uuid,
  p_action text,
  p_effective_date date,
  p_reason text,
  p_remarks text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_driver record;
  v_current public.driver_vehicle_assignments%rowtype;
  v_source_assignment_id uuid;
  v_leave_history_id uuid;
  v_leave_start_date date;
  v_role text;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  v_role := public.current_user_role();
  if v_role is null or v_role not in ('super_admin', 'adda_admin') then
    raise exception using errcode = '42501', message = 'Only Adda Admin or Super Admin may change Driver availability';
  end if;
  if p_driver_id is null or p_action is null or p_action not in ('remove', 'on_leave', 'mark_available') then
    raise exception using errcode = '22004', message = 'Driver and a supported assignment action are required';
  end if;

  select d.id, d.adda_id into v_driver
  from public.drivers d where d.id = p_driver_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Driver not found';
  end if;
  if not public.is_super_admin()
     and v_driver.adda_id is distinct from public.current_user_adda_id() then
    raise exception using errcode = '42501', message = 'Driver belongs to another Adda';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_driver_id::text, 310001));

  if p_action = 'mark_available' then
    if p_effective_date is null then
      raise exception using errcode = '22004', message = 'Return date is required to mark the Driver available';
    end if;
    select leave_history.source_assignment_id, leave_history.id, leave_history.on_leave_since
      into v_source_assignment_id, v_leave_history_id, v_leave_start_date
    from public.driver_leave_history leave_history
    where leave_history.driver_id = p_driver_id and leave_history.adda_id = v_driver.adda_id
      and leave_history.available_on is null
    for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Driver is not on leave';
    end if;
    if p_effective_date < v_leave_start_date then
      raise exception using errcode = '22007', message = 'Return date cannot be before the leave start date';
    end if;
    update public.driver_leave_history
    set available_on = p_effective_date,
        available_by = auth.uid()
    where id = v_leave_history_id and driver_id = p_driver_id
      and adda_id = v_driver.adda_id and available_on is null;
    if not found then
      raise exception using errcode = '23514', message = 'Active Driver leave history could not be closed';
    end if;
    return v_source_assignment_id;
  end if;

  if p_action not in ('remove', 'on_leave') then
    raise exception using errcode = '22023', message = 'Unsupported Driver assignment action';
  end if;
  if p_effective_date is null
     or nullif(pg_catalog.btrim(p_reason), '') is null
     or nullif(pg_catalog.btrim(p_remarks), '') is null then
    raise exception using errcode = '22004', message = 'Effective date, reason and remarks are required';
  end if;

  select assignment.* into v_current
  from public.driver_vehicle_assignments assignment
  where assignment.driver_id = p_driver_id and assignment.adda_id = v_driver.adda_id
    and assignment.end_date is null
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Driver has no current Vehicle assignment';
  end if;
  if p_effective_date <= v_current.start_date then
    raise exception using errcode = '22007', message = 'Action date must be after the current assignment start date';
  end if;

  update public.driver_vehicle_assignments
  set end_date = p_effective_date - 1,
      closure_action = case when p_action = 'remove' then 'removed' else 'on_leave' end,
      closure_effective_date = p_effective_date,
      closure_actor_id = auth.uid(),
      shift_reason = nullif(pg_catalog.btrim(p_reason), ''),
      remarks = nullif(pg_catalog.btrim(p_remarks), ''),
      updated_at = pg_catalog.now()
  where id = v_current.id;

  if p_action = 'on_leave' then
    insert into public.driver_leave_history(driver_id, adda_id, source_assignment_id, on_leave_since, reason, remarks, created_by)
    values (p_driver_id, v_driver.adda_id, v_current.id, p_effective_date,
      pg_catalog.btrim(p_reason), pg_catalog.btrim(p_remarks), auth.uid())
    returning id into v_leave_history_id;
  end if;
  return v_current.id;
end;
$$;
alter function public.manage_driver_assignment_action(uuid, text, date, text, text) owner to postgres;
revoke all on function public.manage_driver_assignment_action(uuid, text, date, text, text) from public, anon;
grant execute on function public.manage_driver_assignment_action(uuid, text, date, text, text) to authenticated;
comment on function public.manage_driver_assignment_action(uuid, text, date, text, text) is
  'Closes a Driver assignment for removal/on-leave or marks an on-leave Driver available. Does not modify salary or account records.';

commit;
