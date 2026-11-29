-- Quantidade de especialidades por perfil: livre (antes era no máximo 5). O que limita, na prática, é que cada especialidade
-- precisa pertencer a uma das categorias do perfil. Idempotente.

create or replace function public.set_provider_specialties(p_provider uuid, p_specialty_ids int[], p_custom text default null)
returns void
language plpgsql security definer set search_path = public as $$
declare ids int[]; v_condo uuid; v_custom text := nullif(trim(coalesce(p_custom, '')), '');
begin
  if not public.can_edit_provider(p_provider) then raise exception 'sem permissão'; end if;
  select array_agg(distinct x) into ids from unnest(coalesce(p_specialty_ids, '{}'::int[])) x where x is not null;
  ids := coalesce(ids, '{}'::int[]);
  if v_custom is not null and char_length(v_custom) not between 2 and 40 then raise exception 'especialidade inválida'; end if;
  select condo_id into v_condo from public.providers where id = p_provider;
  if exists (select 1 from unnest(ids) x
              where not exists (select 1 from public.specialties s
                                  join public.provider_categories pc on pc.category_id = s.category_id and pc.provider_id = p_provider
                                 where s.id = x)) then
    raise exception 'especialidade fora das categorias do perfil';
  end if;
  delete from public.provider_specialties where provider_id = p_provider and specialty_id <> all (ids);
  insert into public.provider_specialties (provider_id, specialty_id, condo_id)
    select p_provider, x, v_condo from unnest(ids) x on conflict do nothing;
  -- texto novo (ou alterado) volta para a fila de análise do admin
  update public.providers
     set custom_specialty = v_custom,
         custom_specialty_reviewed = case when v_custom is distinct from custom_specialty then false else custom_specialty_reviewed end
   where id = p_provider;
end $$;
grant execute on function public.set_provider_specialties(uuid, int[], text) to authenticated;

-- Atribuição pelo administrador: não pula mais quem já tem 5 (só quem não tem a categoria da especialidade).
create or replace function public.assign_specialty(p_condo uuid, p_specialty_id int, p_provider_ids uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare v_cat int; n int := 0;
begin
  if not public.is_admin(p_condo) then raise exception 'apenas administradores'; end if;
  select category_id into v_cat from public.specialties where id = p_specialty_id;
  if v_cat is null then raise exception 'especialidade não encontrada'; end if;
  create temp table _elig on commit drop as
    select p.id from public.providers p
     where p.condo_id = p_condo and p.id = any (p_provider_ids)
       and exists (select 1 from public.provider_categories pc where pc.provider_id = p.id and pc.category_id = v_cat);
  insert into public.provider_specialties (provider_id, specialty_id, condo_id)
    select id, p_specialty_id, p_condo from _elig on conflict do nothing;
  update public.providers set custom_specialty = null, custom_specialty_reviewed = false where id in (select id from _elig);
  get diagnostics n = row_count;
  drop table if exists _elig;
  return n;
end $$;
grant execute on function public.assign_specialty(uuid, int, uuid[]) to authenticated;
