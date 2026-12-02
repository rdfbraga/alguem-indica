-- ============================================================================
-- REPLICAR PRESTADORES de uma região para outro condomínio/região — rode no SQL Editor do Supabase.
--
-- COMO USAR
--  1) Rode este arquivo inteiro uma vez (ele só cria uma função temporária de apoio).
--  2) Rode a linha SELECT do fim, com os seus valores. A resposta aparece como TABELA de resultado.
--     Com "false" ela só mostra o que seria copiado (não grava nada). Conferiu? Troque para "true" e rode de novo.
--  3) Opcional: rode a última linha (DROP FUNCTION) para apagar a função.
--
-- O que é copiado: nome, descrição, WhatsApp, foto (o mesmo arquivo), categorias, especialidades, Instagram, site,
--   horários e palavras de busca. Só perfis ATIVOS.
-- O que NÃO é copiado: avaliações (são opinião dos vizinhos de lá), dono do perfil, plano, vitrine e quem indicou.
-- Os perfis chegam como "externo" e em nome do e-mail informado. Quem já tem o mesmo WhatsApp na região de destino é pulado.
-- Pode rodar de novo sem duplicar.
-- ============================================================================
create or replace function public._replicar_prestadores(
  p_origem_regiao text,   -- slug da REGIÃO de origem
  p_destino_condo text,   -- slug do CONDOMÍNIO que receberá os perfis (se o destino é uma região, use um condomínio dela)
  p_admin_email   text,   -- e-mail de quem aparece como autor dos perfis copiados (precisa ter conta no app)
  p_aplicar       boolean default false,
  p_limite        int default 1000)
returns setof text
language plpgsql as $$
declare
  v_regiao uuid; v_destino uuid; v_dest_regiao uuid; v_admin uuid;
  v_total int := 0; v_pre int := 0; v_novo uuid; r record;
begin
  select id into v_regiao from public.regions where slug = lower(p_origem_regiao);
  if v_regiao is null then raise exception 'Região de origem "%" não encontrada.', p_origem_regiao; end if;
  select id, region_id into v_destino, v_dest_regiao from public.condominiums where slug = lower(p_destino_condo);
  if v_destino is null then raise exception 'Condomínio de destino "%" não encontrado.', p_destino_condo; end if;
  if v_dest_regiao = v_regiao then raise exception 'O destino já está na região de origem: os perfis já são compartilhados, não precisa copiar.'; end if;
  select id into v_admin from auth.users where lower(email) = lower(p_admin_email);
  if v_admin is null then raise exception 'E-mail "%" não encontrado entre os usuários.', p_admin_email; end if;

  -- total de perfis que seriam copiados (mostrado na PRIMEIRA linha da prévia, para aparecer sem rolar a tabela)
  select count(*) into v_pre from (
    select p.id from public.providers p
     where p.status = 'active'
       and p.condo_id in (select id from public.condominiums where region_id = v_regiao)
       and not exists (
         select 1 from public.providers q
          where q.whatsapp = p.whatsapp
            and (q.condo_id = v_destino
                 or (v_dest_regiao is not null and q.condo_id in (select id from public.condominiums where region_id = v_dest_regiao))))
     limit p_limite) s;
  if not p_aplicar then
    return next 'PRÉVIA: ' || v_pre || ' perfis seriam copiados para "' || p_destino_condo || '". Nada foi gravado. Para copiar, troque false por true e rode de novo.';
    return next '--- primeiros 40 nomes ---';
  end if;

  for r in
    select p.* from public.providers p
     where p.status = 'active'
       and p.condo_id in (select id from public.condominiums where region_id = v_regiao)
       and not exists (
         select 1 from public.providers q
          where q.whatsapp = p.whatsapp
            and (q.condo_id = v_destino
                 or (v_dest_regiao is not null and q.condo_id in (select id from public.condominiums where region_id = v_dest_regiao))))
     order by p.created_at
     limit p_limite
  loop
    v_total := v_total + 1;
    if not p_aplicar then
      if v_total <= 40 then return next 'Copiaria: ' || r.name || ' (' || r.whatsapp || ')'; end if;
      continue;
    end if;
    insert into public.providers (condo_id, category_id, created_by, name, description, whatsapp, photo_url, kind, block,
                                  instagram, website, hours_text, custom_category, custom_specialty, search_tags)
    values (v_destino, r.category_id, v_admin, r.name, r.description, r.whatsapp, r.photo_url, 'external', null,
            r.instagram, r.website, r.hours_text, r.custom_category, r.custom_specialty, r.search_tags)
    returning id into v_novo;
    -- a triagem automática dispara em cadastros em massa: mantém o estado que o perfil tinha na origem
    update public.providers set flagged = r.flagged, flag_reason = r.flag_reason where id = v_novo;
    insert into public.provider_categories (provider_id, category_id, condo_id)
      select v_novo, pc.category_id, v_destino from public.provider_categories pc where pc.provider_id = r.id
      on conflict do nothing;
    insert into public.provider_specialties (provider_id, specialty_id, condo_id)
      select v_novo, ps.specialty_id, v_destino from public.provider_specialties ps where ps.provider_id = r.id
      on conflict do nothing;
  end loop;

  if p_aplicar then
    return next 'PRONTO! ' || v_total || ' perfis copiados para "' || p_destino_condo || '".';
  else
    if v_total > 40 then return next '... e mais ' || (v_total - 40) || ' perfis.'; end if;
  end if;
end $$;

-- ───── RODE ESTA LINHA (edite os valores) ─────
select * from public._replicar_prestadores('parque-barueri', 'residenciais-alpha', 'seu@email.com', false);

-- Para apagar a função depois de usar:
-- drop function public._replicar_prestadores(text, text, text, boolean, int);
