create or replace function public.validate_employee_tenant_relations()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Branch must belong to the employee company';
  end if;
  if new.department_id is not null and not exists (
    select 1 from public.departments
    where id = new.department_id and company_id = new.company_id
  ) then
    raise exception 'Department must belong to the employee company';
  end if;
  if new.designation_id is not null and not exists (
    select 1 from public.designations
    where id = new.designation_id and company_id = new.company_id
  ) then
    raise exception 'Designation must belong to the employee company';
  end if;
  if length(trim(new.employee_code)) < 1 then
    raise exception 'Employee code is required';
  end if;
  if length(trim(new.full_name)) < 2 then
    raise exception 'Employee full name is required';
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_tenant_relations on public.employees;
create trigger employees_validate_tenant_relations
before insert or update on public.employees
for each row execute function public.validate_employee_tenant_relations();

create or replace function public.validate_department_branch_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Department branch must belong to the department company';
  end if;
  return new;
end;
$$;

drop trigger if exists departments_validate_branch_tenant on public.departments;
create trigger departments_validate_branch_tenant
before insert or update on public.departments
for each row execute function public.validate_department_branch_tenant();

create index employees_company_name_idx on public.employees(company_id, full_name);
create index branches_company_name_idx on public.company_branches(company_id, name);
create index departments_company_name_idx on public.departments(company_id, name);
create index designations_company_name_idx on public.designations(company_id, name);
