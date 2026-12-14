-- Vértice Gestão — corrige vínculo por empresa dos itens de orçamento
-- Compatibiliza registros criados pelo editor seguro (GitHub Pages) com o editor administrativo.
-- Não remove nem recria dados.

begin;

alter table public.orcamento_projetos
  add column if not exists empresa_id uuid;
alter table public.orcamento_mao_obra
  add column if not exists empresa_id uuid;

-- Corrige registros anteriores que foram gravados sem o vínculo da empresa.
update public.orcamento_projetos p
   set empresa_id = o.empresa_id
  from public.orcamentos o
 where p.orcamento_id = o.id
   and p.empresa_id is distinct from o.empresa_id;

update public.orcamento_mao_obra m
   set empresa_id = o.empresa_id
  from public.orcamentos o
 where m.orcamento_id = o.id
   and m.empresa_id is distinct from o.empresa_id;

-- Mantém o vínculo correto automaticamente nos próximos inserts/updates.
create or replace function public.preencher_empresa_itens_orcamento_relacionados()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_empresa_id uuid;
begin
  select empresa_id into v_empresa_id
    from public.orcamentos
   where id = new.orcamento_id;

  if v_empresa_id is null then
    raise exception 'Orçamento não encontrado para vincular os itens à empresa.';
  end if;

  new.empresa_id := v_empresa_id;
  return new;
end;
$$;

drop trigger if exists preencher_empresa_orcamento_projetos on public.orcamento_projetos;
create trigger preencher_empresa_orcamento_projetos
before insert or update of orcamento_id, empresa_id
on public.orcamento_projetos
for each row execute function public.preencher_empresa_itens_orcamento_relacionados();

drop trigger if exists preencher_empresa_orcamento_mao_obra on public.orcamento_mao_obra;
create trigger preencher_empresa_orcamento_mao_obra
before insert or update of orcamento_id, empresa_id
on public.orcamento_mao_obra
for each row execute function public.preencher_empresa_itens_orcamento_relacionados();

insert into public.sistema_migrations(versao, descricao)
values (
  '17-vinculo-empresa-itens-orcamento',
  'Corrige vínculo de empresa em projetos e mão de obra de orçamentos; compatibiliza editores'
)
on conflict (versao) do nothing;

commit;
