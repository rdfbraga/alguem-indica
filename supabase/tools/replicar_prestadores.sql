-- ============================================================================
-- REPLICAR PRESTADORES de uma região para outro condomínio/região — rode no SQL Editor do Supabase.
-- 1) Edite os 5 valores marcados com <<< EDITE.
-- 2) Rode primeiro com v_aplicar = false: mostra QUANTOS e QUAIS seriam copiados, sem gravar nada.
-- 3) Conferiu? Troque para v_aplicar = true e rode de novo.
--
-- O que é copiado: nome, descrição, WhatsApp, foto (o mesmo arquivo), categorias, especialidades, Instagram, site,
--   horários e palavras de busca. Só perfis ATIVOS.
-- O que NÃO é copiado: avaliações (são opinião dos vizinhos de lá), dono do perfil, plano, vitrine e quem indicou.
-- Os perfis chegam como "externo" (quem mora no condomínio de origem não mora no de destino) e em nome do administrador
-- abaixo. Quem já tem o mesmo WhatsApp na região de destino é pulado. Pode rodar de novo sem duplicar.
-- ============================================================================
do $$
declare
  v_origem_regiao text    := 'parque-barueri';         -- <<< EDITE: identificador (slug) da REGIÃO de origem
  v_destino_condo text    := 'residenciais-alpha';     -- <<< EDITE: slug do CONDOMÍNIO que receberá os perfis (se o destino é uma região, escolha um condomínio dela: todos da região passam a ver)
  v_admin_email   text    := 'seu@email.com';          -- <<< EDITE: e-mail de quem aparece como autor dos perfis copiados (precisa ter conta no app)
  v_aplicar       boolean := false;                    -- <<< EDITE: false = só mostrar; true = copiar de verdade
  v_limite        int     := 1000;                     -- <<< EDITE: máximo de perfis por execução
  v_regiao uuid; v_destino uuid; v_dest_regiao uuid; v_admin uuid;
  v_ids uuid[]; v_total int := 0; v_novo uuid; r record;
begin
  select id into v_regiao from public.regions where slug = lower(v_origem_regiao);
  if v_regiao is null then raise exception 'Região de origem "%" não encontrada.', v_origem_regiao; end if;
  select id, region_id into v_destino, v_dest_regiao from public.condominiums where slug = lower(v_destino_condo);
  if v_destino is null then raise exception 'Condomínio de destino "%" não encontrado.', v_destino_condo; end if;
  if v_dest_regiao = v_regiao then raise exception 'O destino já está na região de origem: os perfis já são compartilhados, não precisa copiar.'; end if;
  select id into v_admin from auth.users where lower(email) = lower(v_admin_email);
  if v_admin is null then raise exception 'E-mail "%" não encontrado entre os usuários.', v_admin_email; end if;

  for r in
    select p.* from public.providers p
     where p.status = 'active'
       and p.condo_id in (select id from public.condominiums where region_id = v_regiao)
       -- pula quem já existe no destino (mesmo WhatsApp no condomínio ou na região de destino)
       and not exists (
         select 1 from public.providers q
          where q.whatsapp = p.whatsapp
            and (q.condo_id = v_destino
                 or (v_dest_regiao is not null and q.condo_id in (select id from public.condominiums where region_id = v_dest_regiao))))
     order by p.created_at
     limit v_limite
  loop
    v_total := v_total + 1;
    if not v_aplicar then
      raise notice 'Copiaria: % (%)', r.name, r.whatsapp;
      continue;
    end if;
    insert into public.providers (condo_id, category_id, created_by, name, description, whatsapp, photo_url, kind, block,
                                  instagram, website, hours_text, custom_category, custom_specialty, search_tags)
    values (v_destino, r.category_id, v_admin, r.name, r.description, r.whatsapp, r.photo_url, 'external', null,
            r.instagram, r.website, r.hours_text, r.custom_category, r.custom_specialty, r.search_tags)
    returning id into v_novo;
    -- a triagem automática dispara em cadastros em massa ("muitos cadastros do mesmo autor"): mantém o estado que o perfil tinha na origem
    update public.providers set flagged = r.flagged, flag_reason = r.flag_reason where id = v_novo;
    -- demais categorias (a principal já foi criada pelo cadastro)
    insert into public.provider_categories (provider_id, category_id, condo_id)
      select v_novo, pc.category_id, v_destino from public.provider_categories pc where pc.provider_id = r.id
      on conflict do nothing;
    insert into public.provider_specialties (provider_id, specialty_id, condo_id)
      select v_novo, ps.specialty_id, v_destino from public.provider_specialties ps where ps.provider_id = r.id
      on conflict do nothing;
  end loop;

  if v_aplicar then
    raise notice 'Pronto! % perfis copiados para "%".', v_total, v_destino_condo;
  else
    raise notice 'PRÉVIA: % perfis seriam copiados para "%". Para gravar, troque v_aplicar para true e rode de novo.', v_total, v_destino_condo;
  end if;
end $$;
