CREATE OR REPLACE FUNCTION public.quo_convert_document(p_source_id uuid, p_target_type text, p_actor text DEFAULT 'White Saffron'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  src public.quo_documents%rowtype;
  target public.quo_documents%rowtype;
  existing public.quo_documents%rowtype;
  root_deal uuid;
  target_status text;
  v_invoice_terms text;
  v_validity integer:=15;
  v_today date:=(timezone('Indian/Maldives',now()))::date;
  v_due date;
  actor text:=public.quo_current_actor_name();
begin
  if not public.quo_is_active_user() then raise exception 'Active Quo user required'; end if;
  select * into src from public.quo_documents where id=p_source_id and deleted_at is null for update;
  if not found then raise exception 'Source document not found'; end if;
  if src.status in ('Cancelled','Superseded') then raise exception 'Cancelled or superseded document cannot be converted'; end if;

  if src.document_type='quotation' and p_target_type not in ('proforma','invoice') then
    raise exception 'Quotation can convert only to Payment Request or Invoice';
  elsif src.document_type='proforma' and p_target_type<>'invoice' then
    raise exception 'Proforma can convert only to Invoice';
  elsif src.document_type not in ('quotation','proforma') then
    raise exception 'This document cannot be converted';
  end if;

  root_deal:=coalesce(src.deal_id,case when src.document_type='quotation' then src.id else src.source_document_id end,src.id);
  select * into existing from public.quo_documents d
   where d.deal_id=root_deal and d.document_type=p_target_type and d.deleted_at is null and d.status not in ('Cancelled','Superseded')
   order by d.created_at limit 1;
  if found then return jsonb_build_object('created',false,'document',to_jsonb(existing)); end if;

  select qs.invoice_terms,coalesce(qs.default_validity_days,15)::integer into v_invoice_terms,v_validity
    from public.quo_settings qs where qs.id=1;
  v_due:=v_today+greatest(v_validity,0);
  target_status:=case when p_target_type='proforma' then 'Awaiting Payment' else 'Draft' end;

  insert into public.quo_documents(
    document_number,document_type,status,currency,creation_date,expires_on,
    customer_name,customer_phone,customer_address,event_name,service_enabled,service_type,service_from,service_to,service_pax,service_label,venue,
    items,gst_mode,gst_rate,discount,show_gst,include_menu,menu_title,menu_text,use_advance,advance_percent,advance_due,
    bank,account_no,slip_via,slip_contact,paid_amount,payment_reference,extra_terms,source_document_id,deal_id,created_by_name,updated_by_name,payment_status
  ) values (
    'NEW',p_target_type,target_status,src.currency,src.creation_date,v_due,
    src.customer_name,src.customer_phone,src.customer_address,src.event_name,src.service_enabled,src.service_type,src.service_from,src.service_to,src.service_pax,src.service_label,src.venue,
    src.items,src.gst_mode,src.gst_rate,src.discount,src.show_gst,src.include_menu,src.menu_title,src.menu_text,false,0,null,
    src.bank,src.account_no,src.slip_via,src.slip_contact,0,null,
    case when p_target_type='invoice' then nullif(trim(coalesce(v_invoice_terms,'')),'') else null end,
    src.id,root_deal,actor,actor,case when p_target_type='invoice' then 'Unpaid' else 'Not Applicable' end
  ) returning * into target;

  if src.document_type='quotation' then
    update public.quo_documents set status='Confirmed',deal_id=root_deal where id=src.id;
  else
    update public.quo_documents set status='Converted',deal_id=root_deal where id=src.id;
  end if;
  return jsonb_build_object('created',true,'document',to_jsonb(target));
end;
$function$;

CREATE OR REPLACE FUNCTION public.quo_guard_workflow_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  root_deal uuid := coalesce(new.deal_id,old.deal_id,old.id);
  has_pi boolean;
  has_invoice boolean;
  internal_change boolean := coalesce(current_setting('quo.allow_document_revision',true),'0')='1';
begin
  if new.status is not distinct from old.status then return new; end if;

  if not internal_change and new.status in ('Cancelled','Superseded') then
    raise exception 'Use the Quo Void or Amend action for this status change';
  end if;

  if internal_change then return new; end if;

  if old.document_type='quotation' then
    select exists(
      select 1 from public.quo_documents d
       where d.deleted_at is null and d.status not in ('Cancelled','Superseded')
         and d.document_type in ('proforma','invoice')
         and (d.source_document_id=old.id or d.deal_id=root_deal)
    ) into has_pi;
    if new.status='Confirmed' and not has_pi then
      raise exception 'Confirming a quotation requires a linked Payment Request or Invoice';
    end if;
    if old.status='Confirmed' and new.status<>'Confirmed' and has_pi then
      raise exception 'This quotation has an active Payment Request or Invoice. Resolve that document first.';
    end if;
  elsif old.document_type='proforma' then
    select exists(
      select 1 from public.quo_documents d
       where d.deleted_at is null and d.status not in ('Cancelled','Superseded')
         and d.document_type='invoice'
         and (d.source_document_id=old.id or d.deal_id=root_deal)
    ) into has_invoice;
    if new.status='Converted' and not has_invoice then
      raise exception 'Converted status requires a linked Invoice';
    end if;
    if old.status='Converted' and new.status<>'Converted' and has_invoice then
      raise exception 'This Proforma has an active Invoice and must remain Converted';
    end if;
  end if;
  return new;
end;
$function$;
