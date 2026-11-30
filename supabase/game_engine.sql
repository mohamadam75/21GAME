-- 21GAME secure server-side game engine (demo chips only)
-- Run this entire file once in Supabase Dashboard > SQL Editor.
-- Private cards/v_deck stay in table_private_state; clients cannot read that table directly.

create or replace function public.game_action(p_table_id integer, p_action text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  t public.game_tables;
  ps public.table_public_state;
  priv public.table_private_state;
  seat_count integer;
  banker uuid;
  active uuid;
  next_uid uuid;
  seat_ids uuid[];
  v_deck jsonb;
  v_hands jsonb;
  gs jsonb;
  card jsonb;
  rank_text text;
  score integer;
  my_hand jsonb;
  my_score integer;
  banker_hand jsonb;
  banker_score integer;
  opponent_hand jsonb;
  opponent_score integer;
  result_text text;
  stake_amount bigint;
  bank_amount bigint;
  phase text;
  i integer;
  j integer;
  draw_index integer;
  wager_amount bigint;
  hands_played integer;
  bankers_completed integer;
  force_handover boolean;
  same_banker boolean;
begin
  if uid is null then raise exception 'login_required'; end if;
  if p_action not in ('start','draw','draw_two','stand','close','pause','resume','handover') then raise exception 'invalid_action'; end if;

  select * into t from public.game_tables where id=p_table_id for update;
  if not found then raise exception 'table_not_found'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=uid) then
    raise exception 'not_seated_at_table';
  end if;

  insert into public.table_public_state(table_id,status,bank_amount,round_no,public_message)
  values(p_table_id,'waiting',0,0,'')
  on conflict (table_id) do nothing;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  insert into public.table_private_state(table_id,deck,hands,game_state)
  values(p_table_id,'[]'::jsonb,'{}'::jsonb,'{}'::jsonb)
  on conflict (table_id) do nothing;
  select * into priv from public.table_private_state where table_id=p_table_id for update;

  if p_action='start' and ps.status='settled' and ps.banker_user_id is not null then
    if ps.updated_at > now()-interval '3 seconds' then
      return jsonb_build_object('status',ps.status,'waiting',true,'bank_amount',ps.bank_amount);
    end if;
    banker:=ps.banker_user_id;
    hands_played:=coalesce((priv.game_state->>'banker_hands_played')::integer,0);
    force_handover:=coalesce((priv.game_state->>'force_handover')::boolean,false);
    same_banker:=ps.bank_amount>0 and hands_played<3 and not force_handover;
    if same_banker then
      select s.user_id into next_uid from public.table_seats s
      where s.table_id=p_table_id and s.user_id<>banker
        and s.seat_no < coalesce((select seat_no from public.table_seats
          where table_id=p_table_id and user_id=nullif(priv.game_state->>'current_opponent','')::uuid),2147483647)
      order by s.seat_no desc limit 1;
      if next_uid is null then
        select user_id into next_uid from public.table_seats where table_id=p_table_id and user_id<>banker order by seat_no desc limit 1;
      end if;
      bank_amount:=ps.bank_amount;
      gs:=coalesce(priv.game_state,'{}'::jsonb);
    else
      if coalesce(ps.bank_amount,0)>0 then
        update public.profiles set demo_chips=demo_chips+ps.bank_amount where id=banker;
        insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
          values(banker,ps.bank_amount,'refund','تسویه بانک پایان دوره بانکداری در میز '||p_table_id,banker);
      end if;
      select user_id into next_uid from public.table_seats
        where table_id=p_table_id and seat_no < (select seat_no from public.table_seats where table_id=p_table_id and user_id=banker)
        order by seat_no desc limit 1;
      if next_uid is null then
        select user_id into next_uid from public.table_seats where table_id=p_table_id order by seat_no desc limit 1;
      end if;
      if next_uid is null then raise exception 'need_two_players'; end if;
      select count(*) into seat_count from public.table_seats where table_id=p_table_id;
      gs:=coalesce(priv.game_state,'{}'::jsonb);
      bankers_completed:=coalesce((gs->>'bankers_completed')::integer,0)+1;
      gs:=jsonb_set(gs,'{bankers_completed}',to_jsonb(bankers_completed),true);
      gs:=jsonb_set(gs,'{pending_banker_id}',to_jsonb(next_uid::text),true);
      if ((gs->>'session_deadline') is not null and (gs->>'session_deadline')::timestamptz<=now())
         or ((gs->>'session_deadline') is null and (gs->>'game_started_at')::timestamptz<=now()-interval '1 hour') then
        gs:=jsonb_set(gs,'{time_vote}',jsonb_build_object('status','open','kind',case when gs->>'session_deadline' is null then 'initial' else 'extension' end,'votes','{}'::jsonb),true);
        update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
        update public.table_public_state set status='waiting',banker_user_id=null,active_user_id=null,bank_amount=0,
          public_message=case when gs->'time_vote'->>'kind'='initial' then 'یک ساعت از شروع بازی گذشته؛ زمان ادامه بازی را انتخاب کنید' else 'زمان توافق‌شده بازی به پایان رسیده؛ درباره تمدید یا پایان رأی دهید' end,
          updated_at=now() where table_id=p_table_id;
        return jsonb_build_object('status','waiting','time_vote',true,'pending_banker_id',next_uid);
      elsif bankers_completed>=seat_count and next_uid::text=gs->>'initial_banker_id' then
        gs:=jsonb_set(gs,'{cycle_vote}',jsonb_build_object('status','open','votes','{}'::jsonb),true);
        update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
        update public.table_public_state set status='waiting',banker_user_id=null,active_user_id=null,bank_amount=0,
          public_message='یک چرخه کامل بانکداری تمام شد؛ برای ادامه یا آس‌کشی مجدد رأی دهید',updated_at=now()
          where table_id=p_table_id;
        return jsonb_build_object('status','waiting','cycle_vote',true,'pending_banker_id',next_uid);
      end if;
      if not exists(select 1 from public.profiles where id=next_uid and demo_chips>=t.stake*3) then raise exception 'banker_needs_three_stakes'; end if;
      banker:=next_uid;
      update public.profiles set demo_chips=demo_chips-(t.stake*3) where id=banker;
      insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
        values(banker,-(t.stake*3),'game_stake','شروع دوره جدید بانکداری میز '||p_table_id,banker);
      bank_amount:=t.stake*3;
      select user_id into next_uid from public.table_seats
        where table_id=p_table_id and user_id<>banker
          and seat_no < (select seat_no from public.table_seats where table_id=p_table_id and user_id=banker)
        order by seat_no desc limit 1;
      if next_uid is null then
        select user_id into next_uid from public.table_seats where table_id=p_table_id and user_id<>banker order by seat_no desc limit 1;
      end if;
      gs:=jsonb_set(gs,'{pending_banker_id}','null'::jsonb,true);
      gs:=jsonb_set(gs,'{banker_hands_played}','0'::jsonb,true);
    end if;
    end if;
    if next_uid is null then raise exception 'need_two_players'; end if;
    if not exists(select 1 from public.profiles where id=next_uid and demo_chips>=t.stake) then raise exception 'player_needs_stake'; end if;
    v_deck:=coalesce(priv.deck,'[]'::jsonb);
    if jsonb_array_length(v_deck)<2 then
      select jsonb_agg(x.card order by random()) into v_deck from (
        select jsonb_build_object('rank',r.rank,'suit',su.suit,
          'value',case r.rank when 'A' then 11 when 'K' then 4 when 'Q' then 3 when 'J' then 2 else r.rank::integer end) as card
        from (values ('6'),('7'),('8'),('9'),('10'),('J'),('Q'),('K'),('A')) r(rank)
        cross join (values ('♠'),('♥'),('♦'),('♣')) su(suit)
      ) x;
    end if;
    if same_banker and ps.public_message like 'بازیکن از ۲۱ عبور کرد%' then
      v_hands:=jsonb_build_object(banker::text,coalesce(priv.hands->banker::text,'[]'::jsonb));
    else
      v_hands:='{}'::jsonb;
    end if;
    card:=v_deck->0; v_deck:=v_deck-0;
    v_hands:=jsonb_set(v_hands,array[next_uid::text],jsonb_build_array(card),true);
    if not (same_banker and ps.public_message like 'بازیکن از ۲۱ عبور کرد%') then
      card:=v_deck->0; v_deck:=v_deck-0;
      v_hands:=jsonb_set(v_hands,array[banker::text],jsonb_build_array(card),true);
    end if;
    gs:=jsonb_set(gs,'{phase}','"player_turn"'::jsonb,true);
    gs:=jsonb_set(gs,'{banker_turn}','false'::jsonb,true);
    gs:=jsonb_set(gs,'{current_opponent}',to_jsonb(next_uid::text),true);
    gs:=jsonb_set(gs,'{current_wager}',to_jsonb(t.stake),true);
    gs:=jsonb_set(gs,'{force_handover}','false'::jsonb,true);
    gs:=jsonb_set(gs,'{askechi_cards}','[]'::jsonb,true);
    update public.table_private_state set deck=v_deck,hands=v_hands,game_state=gs,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set status='playing',banker_user_id=banker,active_user_id=next_uid,
      bank_amount=case when same_banker then ps.bank_amount else t.stake*3 end,round_no=coalesce(ps.round_no,0)+1,public_message='دست بعدی به‌صورت خودکار شروع شد',updated_at=now()
      where table_id=p_table_id;
  elsif p_action='start' and ps.status='waiting' and nullif(priv.game_state->>'pending_banker_id','') is not null then
    gs:=coalesce(priv.game_state,'{}'::jsonb);
    if coalesce((gs->>'game_finished')::boolean,false) or coalesce(gs->'cycle_vote'->>'status','')='open' or coalesce(gs->'time_vote'->>'status','')='open' then
      return jsonb_build_object('status','waiting','waiting_for_vote',true);
    end if;
    select count(*) into seat_count from public.table_seats where table_id=p_table_id;
    if coalesce((gs->>'bankers_completed')::integer,0)>=seat_count then
      gs:=jsonb_set(gs,'{cycle_vote}',jsonb_build_object('status','open','votes','{}'::jsonb),true);
      update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
      update public.table_public_state set public_message='یک چرخه کامل بانکداری تمام شد؛ برای ادامه یا آس‌کشی مجدد رأی دهید',updated_at=now() where table_id=p_table_id;
      return jsonb_build_object('status','waiting','cycle_vote',true);
    end if;
    banker:=(gs->>'pending_banker_id')::uuid;
    if not exists(select 1 from public.profiles where id=banker and demo_chips>=t.stake*3) then raise exception 'banker_needs_three_stakes'; end if;
    update public.profiles set demo_chips=demo_chips-(t.stake*3) where id=banker;
    insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
      values(banker,-(t.stake*3),'game_stake','شروع دوره جدید بانکداری میز '||p_table_id,banker);
    select user_id into next_uid from public.table_seats
      where table_id=p_table_id and user_id<>banker
        and seat_no < (select seat_no from public.table_seats where table_id=p_table_id and user_id=banker)
      order by seat_no desc limit 1;
    if next_uid is null then
      select user_id into next_uid from public.table_seats where table_id=p_table_id and user_id<>banker order by seat_no desc limit 1;
    end if;
    if not exists(select 1 from public.profiles where id=next_uid and demo_chips>=t.stake) then raise exception 'player_needs_stake'; end if;
    v_deck:=coalesce(priv.deck,'[]'::jsonb);
    if jsonb_array_length(v_deck)<2 then
      select jsonb_agg(x.card order by random()) into v_deck from (
        select jsonb_build_object('rank',r.rank,'suit',su.suit,
          'value',case r.rank when 'A' then 11 when 'K' then 4 when 'Q' then 3 when 'J' then 2 else r.rank::integer end) as card
        from (values ('6'),('7'),('8'),('9'),('10'),('J'),('Q'),('K'),('A')) r(rank)
        cross join (values ('♠'),('♥'),('♦'),('♣')) su(suit)
      ) x;
    end if;
    card:=v_deck->0;v_deck:=v_deck-0;
    v_hands:=jsonb_build_object(next_uid::text,jsonb_build_array(card));
    card:=v_deck->0;v_deck:=v_deck-0;
    v_hands:=jsonb_set(v_hands,array[banker::text],jsonb_build_array(card),true);
    gs:=jsonb_set(gs,'{phase}','"player_turn"'::jsonb,true);
    gs:=jsonb_set(gs,'{banker_turn}','false'::jsonb,true);
    gs:=jsonb_set(gs,'{current_opponent}',to_jsonb(next_uid::text),true);
    gs:=jsonb_set(gs,'{current_wager}',to_jsonb(t.stake),true);
    gs:=jsonb_set(gs,'{banker_hands_played}','0'::jsonb,true);
    gs:=jsonb_set(gs,'{force_handover}','false'::jsonb,true);
    gs:=jsonb_set(gs,'{pending_banker_id}','null'::jsonb,true);
    gs:=jsonb_set(gs,'{cycle_vote}','null'::jsonb,true);
    gs:=jsonb_set(gs,'{time_vote}','null'::jsonb,true);
    gs:=jsonb_set(gs,'{vote_result}','null'::jsonb,true);
    update public.table_private_state set deck=v_deck,hands=v_hands,game_state=gs,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set status='playing',banker_user_id=banker,active_user_id=next_uid,
      bank_amount=t.stake*3,round_no=coalesce(ps.round_no,0)+1,public_message='بانکدار بعدی طبق ترتیب قبلی انتخاب شد',updated_at=now()
      where table_id=p_table_id;
  elsif p_action='start' then
    if coalesce((priv.game_state->>'game_finished')::boolean,false) then raise exception 'game_finished'; end if;
    if ps.status='playing' then raise exception 'game_already_running'; end if;
    if ps.status='settled' and ps.banker_user_id is not null and ps.bank_amount>0 then
      update public.profiles set demo_chips=demo_chips+ps.bank_amount where id=ps.banker_user_id;
      insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
        values(ps.banker_user_id,ps.bank_amount,'refund','بازگشت ژتون باقی‌مانده از میز '||p_table_id,uid);
    end if;
    select array_agg(user_id order by seat_no),count(*) into seat_ids,seat_count
      from public.table_seats where table_id=p_table_id;
    if seat_count < 2 then raise exception 'need_two_players'; end if;
    if seat_count > t.capacity then raise exception 'table_full'; end if;

    -- Server-side shuffled v_deck: ranks 6-10, J, Q, K, A; four suits each.
    select jsonb_agg(x.card order by random()) into v_deck
    from (
      select jsonb_build_object(
        'rank',r.rank,
        'suit',s.suit,
        'value',case r.rank when 'A' then 11 when 'K' then 4 when 'Q' then 3 when 'J' then 2 else r.rank::integer end
      ) as card
      from (values ('6'),('7'),('8'),('9'),('10'),('J'),('Q'),('K'),('A')) r(rank)
      cross join (values ('♠'),('♥'),('♦'),('♣')) s(suit)
    ) x;

    -- As-keshi: deal in seat order until a player receives an Ace; keep the dealt cards public for the animation.
    v_hands := '{}'::jsonb;
    gs := jsonb_build_object('phase','askechi','cursor',0,'round_no',coalesce(ps.round_no,0)+1,'message','آس‌کشی','askechi_cards','[]'::jsonb,'banker_hands_played',0,'bankers_completed',0,'game_started_at',coalesce(priv.game_state->'game_started_at',to_jsonb(now())),'initial_banker_id',null,'pending_banker_id',null,'session_deadline',priv.game_state->'session_deadline','cycle_vote',null,'time_vote',null,'game_finished',false);
    banker := null;
    i := 0;
    while banker is null loop
      if jsonb_array_length(v_deck)=0 then raise exception 'deck_exhausted'; end if;
      active := seat_ids[(i % seat_count)+1];
      card := v_deck->0;
      v_deck := v_deck - 0;
      v_hands := jsonb_set(v_hands,array[active::text],coalesce(v_hands->active::text,'[]'::jsonb) || jsonb_build_array(card),true);
      gs := jsonb_set(gs,'{askechi_cards}',coalesce(gs->'askechi_cards','[]'::jsonb) || jsonb_build_array(jsonb_build_object('user_id',active,'card',card)),true);
      i := i+1;
      if card->>'rank'='A' then banker := active; end if;
    end loop;

    gs := jsonb_set(gs,'{initial_banker_id}',to_jsonb(banker::text),true);
    stake_amount := t.stake;
    if not exists(select 1 from public.profiles where id=banker and demo_chips >= stake_amount*3) then
      raise exception 'banker_needs_three_stakes';
    end if;
    update public.profiles set demo_chips=demo_chips-(stake_amount*3) where id=banker;
    insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
      values(banker,-(stake_amount*3),'game_stake','شروع بانکداری میز '||p_table_id,banker);

    -- Burn the as-keshi cards, then deal one opening card to every player and the banker.
    v_hands := '{}'::jsonb;
    for j in 1..seat_count loop
      active := seat_ids[j];
      if active <> banker then
        if jsonb_array_length(v_deck)=0 then raise exception 'deck_exhausted'; end if;
        card := v_deck->0;
        v_deck := v_deck - 0;
        v_hands := jsonb_set(v_hands,array[active::text],jsonb_build_array(card),true);
      end if;
    end loop;
    if jsonb_array_length(v_deck)=0 then raise exception 'deck_exhausted'; end if;
    card := v_deck->0;
    v_deck := v_deck - 0;
    v_hands := jsonb_set(v_hands,array[banker::text],jsonb_build_array(card),true);
    v_deck := (select coalesce(jsonb_agg(value order by ord),'[]'::jsonb)
             from jsonb_array_elements(v_deck) with ordinality as d(value,ord));
    select array_agg(user_id order by seat_no) into seat_ids from public.table_seats where table_id=p_table_id;
    select user_id into next_uid from public.table_seats
      where table_id=p_table_id and seat_no <
        (select seat_no from public.table_seats where table_id=p_table_id and user_id=banker)
      order by seat_no desc limit 1;
    if next_uid is null then
      select user_id into next_uid from public.table_seats where table_id=p_table_id order by seat_no desc limit 1;
    end if;
    if next_uid=banker then
      select user_id into next_uid from public.table_seats where table_id=p_table_id and user_id<>banker order by seat_no limit 1;
    end if;
    gs := jsonb_set(gs,'{phase}','"player_turn"'::jsonb,true);
    gs := jsonb_set(gs,'{banker_turn}','false'::jsonb,true);
    gs := jsonb_set(gs,'{used_cards}','0'::jsonb,true);
    gs := jsonb_set(gs,'{paused_users}','[]'::jsonb,true);
    gs := jsonb_set(gs,'{current_opponent}',to_jsonb(next_uid::text),true);
    gs := jsonb_set(gs,'{current_wager}',to_jsonb(t.stake),true);
    update public.table_private_state set deck=v_deck,hands=v_hands,game_state=gs,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set status='playing',banker_user_id=banker,active_user_id=next_uid,
      bank_amount=stake_amount*3,round_no=coalesce(ps.round_no,0)+1,public_message='بانکدار انتخاب شد؛ نوبت بازیکن بعد از بانکدار است',updated_at=now()
      where table_id=p_table_id;
  elsif p_action='pause' then
    gs:=coalesce(priv.game_state,'{}'::jsonb);
    if ps.status='playing' and ps.active_user_id=uid and ps.banker_user_id=uid then
      raise exception 'banker_must_finish_turn_before_pause';
    end if;
    gs:=jsonb_set(gs,'{paused_users}',coalesce(gs->'paused_users','[]'::jsonb)||jsonb_build_array(uid),true);
    gs:=jsonb_set(gs,'{paused_at}',coalesce(gs->'paused_at','{}'::jsonb)||jsonb_build_object(uid::text,now()),true);
    if ps.status='playing' and ps.active_user_id=uid then
      gs:=jsonb_set(gs,'{phase}','"banker_turn"'::jsonb,true);
      gs:=jsonb_set(gs,'{banker_turn}','true'::jsonb,true);
      update public.table_public_state set active_user_id=ps.banker_user_id,public_message='بازیکن موقتاً خارج شد و دست را بست؛ نوبت بانکدار',updated_at=now() where table_id=p_table_id;
    else
      update public.table_public_state set public_message='بازیکن موقتاً خارج شده؛ صندلی محفوظ است',updated_at=now() where table_id=p_table_id;
    end if;
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
  elsif p_action='resume' then
    gs:=coalesce(priv.game_state,'{}'::jsonb);
    select coalesce(jsonb_agg(p.value),'[]'::jsonb) into v_deck from jsonb_array_elements(coalesce(gs->'paused_users','[]'::jsonb)) as p(value) where p.value#>>'{}'<>uid::text;
    gs:=jsonb_set(gs,'{paused_users}',coalesce(v_deck,'[]'::jsonb),true);
    gs:=jsonb_set(gs,'{paused_at}',coalesce(gs->'paused_at','{}'::jsonb)-uid::text,true);
    if coalesce(gs->>'paused_active_user','')=uid::text and ps.status='playing' and ps.active_user_id is null then
      update public.table_public_state set active_user_id=uid,public_message='بازیکن برگشت؛ نوبت او ادامه دارد',updated_at=now() where table_id=p_table_id;
      gs:=gs-'paused_active_user';
    end if;
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
  elsif p_action='handover' then
    if uid<>ps.banker_user_id then raise exception 'banker_only'; end if;
    if ps.bank_amount<t.stake*9 then raise exception 'bank_handover_requires_triple_bank'; end if;
    gs:=coalesce(priv.game_state,'{}'::jsonb);
    gs:=jsonb_set(gs,'{force_handover}','true'::jsonb,true);
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set public_message='بانکدار درخواست تحویل بانکداری داده است؛ دست جاری به پایان می‌رسد' where table_id=p_table_id;
  else
    if ps.status<>'playing' then raise exception 'game_not_running'; end if;
    if ps.active_user_id<>uid then raise exception 'not_your_turn'; end if;
    v_deck:=priv.deck; v_hands:=priv.hands; gs:=priv.game_state;
    if coalesce(gs->>'auto_advance_in_progress','false')<>'true' then
      gs:=jsonb_set(gs,'{auto_hands}',coalesce(gs->'auto_hands','{}'::jsonb)-uid::text,true);
    end if;
    banker:=ps.banker_user_id;
    wager_amount:=coalesce(nullif(gs->>'current_wager','')::bigint,t.stake);
    if p_action in ('draw','draw_two') then
      for draw_index in 1..(case when p_action='draw_two' then 2 else 1 end) loop
        if jsonb_array_length(v_deck)=0 then raise exception 'deck_empty'; end if;
        card:=v_deck->0; v_deck:=v_deck-0;
        v_hands:=jsonb_set(v_hands,array[uid::text],coalesce(v_hands->uid::text,'[]'::jsonb)||jsonb_build_array(card),true);
        select coalesce(sum((x->>'value')::integer),0) into score from jsonb_array_elements(v_hands->uid::text) x;
        exit when score>=21;
      end loop;
      if uid=banker and score>21 then
        gs:=jsonb_set(gs,'{phase}','"settled"'::jsonb,true);
        if coalesce(gs->>'current_opponent','')<>'' and ps.bank_amount>=wager_amount then
          update public.profiles set demo_chips=demo_chips+wager_amount where id=(gs->>'current_opponent')::uuid;
          insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
            values((gs->>'current_opponent')::uuid,wager_amount,'game_win','برد؛ بانکدار از ۲۱ عبور کرد در میز '||p_table_id,banker);
          update public.table_public_state as state set bank_amount=greatest(0,state.bank_amount-wager_amount) where state.table_id=p_table_id;
        end if;
        update public.table_public_state set status='settled',active_user_id=null,public_message='بانکدار از ۲۱ عبور کرد؛ دست تمام شد',updated_at=now() where table_id=p_table_id;
      elsif score>21 then
        gs:=jsonb_set(gs,'{phase}','"settled"'::jsonb,true);
        update public.profiles set demo_chips=demo_chips-wager_amount where id=uid and demo_chips>=wager_amount;
        if not found then raise exception 'insufficient_demo_chips'; end if;
        insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by) values(uid,-wager_amount,'game_loss','باخت در میز '||p_table_id,banker);
        update public.table_public_state as state set status='settled',active_user_id=null,public_message='بازیکن از ۲۱ عبور کرد؛ این دست باخت',bank_amount=state.bank_amount+wager_amount,updated_at=now() where state.table_id=p_table_id;
      elsif score=21 then
        gs:=jsonb_set(gs,'{phase}','"settled"'::jsonb,true);
        if uid=banker then
          update public.profiles set demo_chips=demo_chips-wager_amount where id=(gs->>'current_opponent')::uuid and demo_chips>=wager_amount;
          if not found then raise exception 'insufficient_demo_chips'; end if;
          insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by) values((gs->>'current_opponent')::uuid,-wager_amount,'game_loss','باخت مقابل بانکدار با ۲۱ در میز '||p_table_id,banker);
          update public.table_public_state as state set status='settled',active_user_id=null,public_message='بانکدار به ۲۱ رسید؛ دست تمام شد',bank_amount=state.bank_amount+wager_amount,updated_at=now() where state.table_id=p_table_id;
        else
          update public.profiles set demo_chips=demo_chips+wager_amount where id=uid;
          insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
            values(uid,wager_amount,'game_win','برد با ۲۱ در میز '||p_table_id,banker);
          update public.table_public_state as state set status='settled',active_user_id=null,public_message='بازیکن به ۲۱ رسید؛ این دست برد',bank_amount=greatest(0,state.bank_amount-wager_amount),updated_at=now() where state.table_id=p_table_id;
        end if;
      end if;
    elsif p_action='stand' then
      gs:=jsonb_set(gs,'{phase}','"banker_turn"'::jsonb,true);
      gs:=jsonb_set(gs,'{banker_turn}','true'::jsonb,true);
      update public.table_public_state set active_user_id=banker,public_message='بازیکن بسته؛ نوبت بانکدار',updated_at=now() where table_id=p_table_id;
    elsif p_action='close' then
      if uid<>banker then raise exception 'banker_only'; end if;
      my_hand:=coalesce(v_hands->uid::text,'[]'::jsonb);
      select coalesce(sum((x->>'value')::integer),0) into my_score from jsonb_array_elements(my_hand) x;
      opponent_hand:=coalesce(v_hands->coalesce(gs->>'current_opponent',''),'[]'::jsonb);
      select coalesce(sum((x->>'value')::integer),0) into opponent_score from jsonb_array_elements(opponent_hand) x;
      if my_score>21 or (opponent_score<=21 and opponent_score>my_score) then
        result_text:='بازیکن برنده شد';
        if coalesce((gs->>'current_opponent'),'')<>'' and ps.bank_amount>=wager_amount then
          update public.profiles set demo_chips=demo_chips+wager_amount where id=(gs->>'current_opponent')::uuid;
          insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
            values((gs->>'current_opponent')::uuid,wager_amount,'game_win','برد در برابر بانکدار در میز '||p_table_id,banker);
          update public.table_public_state as state set bank_amount=greatest(0,state.bank_amount-wager_amount) where state.table_id=p_table_id;
        end if;
      else
        if opponent_score=my_score then result_text:='مساوی؛ بانکدار برنده شد';
        elsif opponent_score>21 then result_text:='بازیکن از ۲۱ عبور کرد؛ بانکدار برنده شد';
        else result_text:='بانکدار برنده شد'; end if;
        if coalesce(gs->>'current_opponent','')<>'' then
          update public.profiles set demo_chips=demo_chips-wager_amount where id=(gs->>'current_opponent')::uuid and demo_chips>=wager_amount;
          if not found then raise exception 'insufficient_demo_chips'; end if;
          insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by) values((gs->>'current_opponent')::uuid,-wager_amount,'game_loss','باخت در برابر بانکدار در میز '||p_table_id,banker);
        end if;
        update public.table_public_state as state set bank_amount=state.bank_amount+wager_amount where state.table_id=p_table_id;
      end if;
      gs:=jsonb_set(gs,'{phase}','"settled"'::jsonb,true);
      update public.table_public_state set status='settled',active_user_id=null,public_message=result_text,updated_at=now() where table_id=p_table_id;
    end if;
    if coalesce(gs->>'phase','')='settled' then
      gs:=jsonb_set(gs,'{banker_hands_played}',to_jsonb(coalesce((gs->>'banker_hands_played')::integer,0)+1),true);
    end if;
    update public.table_private_state set deck=v_deck,hands=v_hands,game_state=gs,updated_at=now() where table_id=p_table_id;
  end if;

  if p_action<>'handover' then
    update public.table_public_state set updated_at=now() where table_id=p_table_id;
  end if;
  select * into ps from public.table_public_state where table_id=p_table_id;
  select * into priv from public.table_private_state where table_id=p_table_id;
  my_hand:=coalesce(priv.hands->uid::text,'[]'::jsonb);
  select coalesce(sum((x->>'value')::integer),0) into my_score from jsonb_array_elements(my_hand) x;
  return jsonb_build_object(
    'table_id',p_table_id,'status',ps.status,'banker_user_id',ps.banker_user_id,
    'active_user_id',ps.active_user_id,'bank_amount',ps.bank_amount,'round_no',ps.round_no,
    'message',ps.public_message,'my_hand',my_hand,'my_score',coalesce(my_score,0),
    'phase',coalesce(priv.game_state->>'phase','waiting'),
    'is_banker',ps.banker_user_id=uid
  );
end;
$$;

create or replace function public.game_set_wager(p_table_id integer,p_amount bigint)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  uid uuid:=auth.uid();
  t public.game_tables;
  ps public.table_public_state;
  priv public.table_private_state;
  gs jsonb;
  current_balance bigint;
begin
  if uid is null then raise exception 'login_required'; end if;
  perform 1 from public.game_tables where id=p_table_id for update;
  select * into t from public.game_tables where id=p_table_id;
  if not found then raise exception 'table_not_found'; end if;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  select * into priv from public.table_private_state where table_id=p_table_id for update;
  if ps.status<>'playing' or ps.active_user_id<>uid or ps.banker_user_id=uid then
    raise exception 'not_your_turn';
  end if;
  if p_amount<t.stake or mod(p_amount,t.stake)<>0 or p_amount>ps.bank_amount then
    raise exception 'invalid_wager_amount';
  end if;
  select demo_chips into current_balance from public.profiles where id=uid for update;
  if current_balance<p_amount then raise exception 'insufficient_demo_chips'; end if;
  if not exists(select 1 from jsonb_array_elements(coalesce(priv.hands->uid::text,'[]'::jsonb)) as c(value) where c.value->>'rank' in ('A','10')) then
    raise exception 'bankot_requires_ace_or_ten';
  end if;
  gs:=coalesce(priv.game_state,'{}'::jsonb);
  gs:=jsonb_set(gs,'{current_wager}',to_jsonb(p_amount),true);
  update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
  return jsonb_build_object('ok',true,'wager',p_amount);
end;
$$;

create or replace function public.game_vote(p_table_id integer,p_vote_type text,p_choice text)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  uid uuid:=auth.uid();
  priv public.table_private_state;
  ps public.table_public_state;
  gs jsonb;
  vote_data jsonb;
  votes jsonb;
  vote_count integer;
  seat_count integer;
  continue_count integer;
  askechi_count integer;
  one_count integer;
  two_count integer;
  three_count integer;
  end_count integer;
  winner text;
  kind text;
begin
  if uid is null then raise exception 'login_required'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=uid) then raise exception 'not_seated_at_table'; end if;
  perform 1 from public.game_tables where id=p_table_id for update;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  select * into priv from public.table_private_state where table_id=p_table_id for update;
  gs:=coalesce(priv.game_state,'{}'::jsonb);
  if p_vote_type='cycle' then
    vote_data:=gs->'cycle_vote';
    if coalesce(vote_data->>'status','')<>'open' or p_choice not in ('continue','askechi') then raise exception 'invalid_cycle_vote'; end if;
  elsif p_vote_type='time' then
    vote_data:=gs->'time_vote';
    if coalesce(vote_data->>'status','')<>'open' then raise exception 'invalid_time_vote'; end if;
    kind:=coalesce(vote_data->>'kind','initial');
    if (kind='initial' and p_choice not in ('1h','2h','3h')) or (kind='extension' and p_choice not in ('1h','2h','3h','end')) then raise exception 'invalid_time_choice'; end if;
  else
    raise exception 'invalid_vote_type';
  end if;
  votes:=coalesce(vote_data->'votes','{}'::jsonb);
  if votes ? uid::text then raise exception 'already_voted'; end if;
  votes:=jsonb_set(votes,array[uid::text],to_jsonb(p_choice),true);
  vote_data:=jsonb_set(vote_data,'{votes}',votes,true);
  vote_count:=jsonb_object_length(votes);
  select count(*) into seat_count from public.table_seats where table_id=p_table_id;
  if vote_count>=seat_count then
    if p_vote_type='cycle' then
      select count(*) into continue_count from jsonb_each_text(votes) v where v.value='continue';
      select count(*) into askechi_count from jsonb_each_text(votes) v where v.value='askechi';
      if askechi_count>continue_count then
        gs:=jsonb_set(gs,'{pending_banker_id}','null'::jsonb,true);
        gs:=jsonb_set(gs,'{initial_banker_id}','null'::jsonb,true);
        gs:=jsonb_set(gs,'{bankers_completed}','0'::jsonb,true);
        gs:=jsonb_set(gs,'{vote_result}','"askechi"'::jsonb,true);
      else
        gs:=jsonb_set(gs,'{pending_banker_id}',to_jsonb(coalesce(gs->>'initial_banker_id','')),true);
        gs:=jsonb_set(gs,'{bankers_completed}','0'::jsonb,true);
        gs:=jsonb_set(gs,'{vote_result}','"continue"'::jsonb,true);
      end if;
      gs:=jsonb_set(gs,'{cycle_vote}','null'::jsonb,true);
      update public.table_public_state set public_message=case when askechi_count>continue_count then 'رأی‌گیری تمام شد؛ آس‌کشی مجدد آغاز می‌شود' else 'رأی‌گیری تمام شد؛ ترتیب بانکداری فعلی ادامه پیدا می‌کند' end,updated_at=now() where table_id=p_table_id;
    else
      select count(*) into one_count from jsonb_each_text(votes) v where v.value='1h';
      select count(*) into two_count from jsonb_each_text(votes) v where v.value='2h';
      select count(*) into three_count from jsonb_each_text(votes) v where v.value='3h';
      select count(*) into end_count from jsonb_each_text(votes) v where v.value='end';
      if kind='extension' and end_count>greatest(one_count,two_count,three_count) then
        gs:=jsonb_set(gs,'{game_finished}','true'::jsonb,true);
        gs:=jsonb_set(gs,'{pending_banker_id}','null'::jsonb,true);
        gs:=jsonb_set(gs,'{vote_result}','"end"'::jsonb,true);
        update public.table_public_state set public_message='بازیکنان به پایان بازی رأی دادند؛ تسویه نهایی انجام شد',status='waiting',banker_user_id=null,active_user_id=null,bank_amount=0,updated_at=now() where table_id=p_table_id;
      else
        winner:=case when one_count>=two_count and one_count>=three_count then '1h' when two_count>=three_count then '2h' else '3h' end;
        gs:=jsonb_set(gs,'{session_deadline}',to_jsonb(now()+case winner when '1h' then interval '1 hour' when '2h' then interval '2 hours' else interval '3 hours' end),true);
        gs:=jsonb_set(gs,'{vote_result}',to_jsonb(winner),true);
        update public.table_public_state set public_message='زمان بازی تمدید شد؛ ادامه بازی طبق رأی اکثریت',updated_at=now() where table_id=p_table_id;
      end if;
      gs:=jsonb_set(gs,'{time_vote}','null'::jsonb,true);
    end if;
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
  else
    if p_vote_type='cycle' then gs:=jsonb_set(gs,'{cycle_vote}',vote_data,true);
    else gs:=jsonb_set(gs,'{time_vote}',vote_data,true); end if;
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set public_message='رأی شما ثبت شد؛ منتظر رأی بقیه بازیکنان هستیم',updated_at=now() where table_id=p_table_id;
  end if;
  return jsonb_build_object('ok',true,'votes',votes,'vote_count',vote_count,'seat_count',seat_count);
end;
$$;
revoke all on function public.game_vote(integer,text,text) from public;
grant execute on function public.game_vote(integer,text,text) to authenticated;

create or replace function public.game_my_hand(p_table_id integer)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare uid uuid:=auth.uid(); h jsonb; gs jsonb; ps public.table_public_state; total integer; opponent uuid; visible_hands jsonb:='{}'::jsonb;
begin
  if uid is null then raise exception 'login_required'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=uid) then raise exception 'not_seated_at_table'; end if;
  select * into ps from public.table_public_state where table_id=p_table_id;
  select hands,game_state into h,gs from public.table_private_state where table_id=p_table_id;
  h:=coalesce(h->uid::text,'[]'::jsonb);
  select coalesce(sum((x->>'value')::integer),0) into total from jsonb_array_elements(h) x;
  opponent:=nullif(gs->>'current_opponent','')::uuid;
  if ps.status='settled' and opponent is not null and (uid=ps.banker_user_id or uid=opponent) then
    select jsonb_build_object(
      ps.banker_user_id::text,coalesce(hands->ps.banker_user_id::text,'[]'::jsonb),
      opponent::text,coalesce(hands->opponent::text,'[]'::jsonb)
    ) into visible_hands from public.table_private_state where table_id=p_table_id;
  end if;
  return jsonb_build_object('my_hand',h,'my_score',coalesce(total,0),
    'askechi_cards',case when jsonb_typeof(gs->'askechi_cards')='array' then gs->'askechi_cards' else '[]'::jsonb end,
    'paused_users',coalesce(gs->'paused_users','[]'::jsonb),
    'revealed_hands',visible_hands,
    'phase',coalesce(gs->>'phase','waiting'),
    'status',coalesce(ps.status,'waiting'),'banker_user_id',ps.banker_user_id,'active_user_id',ps.active_user_id,
    'bank_amount',ps.bank_amount,'round_no',ps.round_no,'message',ps.public_message,'is_banker',ps.banker_user_id=uid,
    'banker_hands_played',coalesce((gs->>'banker_hands_played')::integer,0),
    'current_wager',coalesce((gs->>'current_wager')::bigint,0),
    'turn_started_at',ps.updated_at,'server_now',now(),
    'cycle_vote',gs->'cycle_vote','time_vote',gs->'time_vote',
    'pending_banker_id',gs->>'pending_banker_id','game_started_at',gs->>'game_started_at',
    'session_deadline',gs->>'session_deadline','game_finished',coalesce((gs->>'game_finished')::boolean,false),
    'vote_result',gs->>'vote_result');
end;
$$;

revoke all on function public.game_action(integer,text) from public;
revoke all on function public.game_set_wager(integer,bigint) from public;
revoke all on function public.game_vote(integer,text,text) from public;
revoke all on function public.game_my_hand(integer) from public;
grant execute on function public.game_action(integer,text) to authenticated;
grant execute on function public.game_set_wager(integer,bigint) to authenticated;
grant execute on function public.game_vote(integer,text,text) to authenticated;
grant execute on function public.game_my_hand(integer) to authenticated;


-- Leaving a table clears its current hand so a rejoining player never resumes stale cards.
-- Remove only the paused user after the five-minute grace period.
create or replace function public.game_kick_paused_player(p_table_id integer)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  uid uuid:=auth.uid();
  ps public.table_public_state;
  priv public.table_private_state;
  gs jsonb;
  stake_amount bigint;
  remaining_paused jsonb;
begin
  if uid is null then raise exception 'login_required'; end if;
  perform 1 from public.game_tables where id=p_table_id for update;
  if not found then raise exception 'table_not_found'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=uid) then
    return jsonb_build_object('ok',true,'already_removed',true);
  end if;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  select * into priv from public.table_private_state where table_id=p_table_id for update;
  gs:=coalesce(priv.game_state,'{}'::jsonb);
  select stake into stake_amount from public.game_tables where id=p_table_id;

  if ps.banker_user_id=uid then
    if coalesce(ps.bank_amount,0)>0 then
      update public.profiles set demo_chips=demo_chips+ps.bank_amount where id=uid;
      insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
      values(uid,ps.bank_amount,'refund','بازگشت بانک پس از خروج خودکار از میز '||p_table_id,uid);
    end if;
    update public.table_public_state set status='waiting',banker_user_id=null,active_user_id=null,
      bank_amount=0,public_message='بانکدار پس از ۵ دقیقه عدم حضور خارج شد؛ میز آماده شروع جدید است',updated_at=now()
      where table_id=p_table_id;
    update public.table_private_state set deck='[]'::jsonb,hands='{}'::jsonb,game_state='{}'::jsonb,updated_at=now()
      where table_id=p_table_id;
  else
    select coalesce(jsonb_agg(value),'[]'::jsonb) into remaining_paused
    from jsonb_array_elements(coalesce(gs->'paused_users','[]'::jsonb)) as p(value)
    where p.value#>>'{}'<>uid::text;
    gs:=jsonb_set(gs,'{paused_users}',coalesce(remaining_paused,'[]'::jsonb),true);
    gs:=jsonb_set(gs,'{paused_at}',coalesce(gs->'paused_at','{}'::jsonb)-uid::text,true);
    if ps.status='playing' and coalesce(gs->>'current_opponent','')=uid::text then
      gs:=jsonb_set(gs,'{phase}','"settled"'::jsonb,true);
      gs:=jsonb_set(gs,'{abandoned_opponent}','true'::jsonb,true);
      update public.table_public_state set status='settled',active_user_id=null,
        bank_amount=coalesce(bank_amount,0)+stake_amount,
        public_message='بازیکن پس از ۵ دقیقه عدم حضور حذف شد؛ دست به نفع بانکدار تمام شد',updated_at=now()
        where table_id=p_table_id;
    end if;
    update public.table_private_state set game_state=gs,updated_at=now() where table_id=p_table_id;
  end if;
  delete from public.table_seats where table_id=p_table_id and user_id=uid;
  return jsonb_build_object('ok',true,'table_id',p_table_id,'removed_user',uid);
end;
$$;
revoke all on function public.game_kick_paused_player(integer) from public;
grant execute on function public.game_kick_paused_player(integer) to authenticated;

create or replace function public.game_leave_table(p_table_id integer)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  uid uuid:=auth.uid();
  ps public.table_public_state;
begin
  if uid is null then raise exception 'login_required'; end if;
  perform 1 from public.game_tables where id=p_table_id for update;
  if not found then raise exception 'table_not_found'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=uid) then
    raise exception 'not_seated_at_table';
  end if;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  if found and ps.banker_user_id is not null and ps.bank_amount>0 then
    update public.profiles set demo_chips=demo_chips+ps.bank_amount where id=ps.banker_user_id;
    insert into public.wallet_ledger(user_id,amount,entry_type,note,created_by)
    values(ps.banker_user_id,ps.bank_amount,'refund','بازگشت بانک هنگام خروج از میز '||p_table_id,uid);
  end if;
  update public.table_public_state
    set status='waiting',banker_user_id=null,active_user_id=null,bank_amount=0,
        public_message='میز خالی شد؛ برای شروع دست جدید آماده است',updated_at=now()
    where table_id=p_table_id;
  update public.table_private_state
    set deck='[]'::jsonb,hands='{}'::jsonb,game_state='{}'::jsonb,updated_at=now()
    where table_id=p_table_id;
  delete from public.table_seats where table_id=p_table_id and user_id=uid;
  return jsonb_build_object('ok',true,'table_id',p_table_id);
end;
$$;
revoke all on function public.game_leave_table(integer) from public;
grant execute on function public.game_leave_table(integer) to authenticated;


-- Server-authoritative timeout fallback. Any seated player can safely request a tick;
-- the row lock and timestamp check ensure only one client advances a timed-out turn.
create or replace function public.game_auto_advance(p_table_id integer)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  caller uuid:=auth.uid();
  ps public.table_public_state;
  priv public.table_private_state;
  active_hand jsonb;
  active_score integer;
  action_name text;
  auto_hands jsonb;
  auto_count integer;
  old_claim text;
  result_data jsonb;
  stale_user uuid;
begin
  if caller is null then raise exception 'login_required'; end if;
  if not exists(select 1 from public.table_seats where table_id=p_table_id and user_id=caller) then
    raise exception 'not_seated_at_table';
  end if;
  perform 1 from public.game_tables where id=p_table_id for update;
  if not found then raise exception 'table_not_found'; end if;
  select * into ps from public.table_public_state where table_id=p_table_id for update;
  if ps.table_id is null then
    return jsonb_build_object('advanced',false);
  end if;
  select * into priv from public.table_private_state where table_id=p_table_id for update;
  select p.key::uuid into stale_user
  from jsonb_each_text(coalesce(priv.game_state->'paused_at','{}'::jsonb)) as p(key,value)
  where p.value::timestamptz <= now()-interval '5 minutes'
  order by p.value::timestamptz asc
  limit 1;
  if stale_user is not null then
    old_claim:=current_setting('request.jwt.claim.sub',true);
    perform set_config('request.jwt.claim.sub',stale_user::text,true);
    result_data:=public.game_kick_paused_player(p_table_id);
    perform set_config('request.jwt.claim.sub',coalesce(old_claim,''),true);
    return jsonb_build_object('advanced',false,'kicked',true,'result',result_data);
  end if;
  if ps.status<>'playing' or ps.active_user_id is null then
    return jsonb_build_object('advanced',false);
  end if;
  if ps.updated_at > now()-interval '12 seconds' then
    return jsonb_build_object('advanced',false,'waiting',true);
  end if;
  auto_hands:=coalesce(priv.game_state->'auto_hands','{}'::jsonb);
  auto_count:=coalesce((auto_hands->>ps.active_user_id::text)::integer,0);
  if auto_count>=2 then
    auto_hands:=coalesce(priv.game_state,'{}'::jsonb);
    auto_hands:=jsonb_set(auto_hands,'{paused_users}',
      coalesce(auto_hands->'paused_users','[]'::jsonb)||jsonb_build_array(ps.active_user_id),true);
    auto_hands:=jsonb_set(auto_hands,'{paused_active_user}',to_jsonb(ps.active_user_id::text),true);
    auto_hands:=jsonb_set(auto_hands,'{paused_at}',
      coalesce(auto_hands->'paused_at','{}'::jsonb)||jsonb_build_object(ps.active_user_id::text,now()),true);
    update public.table_private_state set game_state=auto_hands,updated_at=now() where table_id=p_table_id;
    update public.table_public_state set active_user_id=null,
      public_message='بازیکن پس از دو دست خودکار موقتاً آفلاین شد؛ با بازگشت او بازی ادامه می‌یابد',
      updated_at=now() where table_id=p_table_id;
    return jsonb_build_object('advanced',false,'paused',true);
  end if;
  active_hand:=coalesce(priv.hands->ps.active_user_id::text,'[]'::jsonb);
  select coalesce(sum((x->>'value')::integer),0) into active_score from jsonb_array_elements(active_hand) x;
  if ps.active_user_id=ps.banker_user_id then
    action_name:=case when active_score<18 and jsonb_array_length(active_hand)<5 then 'draw' else 'close' end;
  else
    action_name:=case when active_score<17 and jsonb_array_length(active_hand)<5 then 'draw' else 'stand' end;
  end if;
  old_claim:=current_setting('request.jwt.claim.sub',true);
  update public.table_private_state
    set game_state=jsonb_set(coalesce(game_state,'{}'::jsonb),'{auto_advance_in_progress}','true'::jsonb,true),
        updated_at=now()
    where table_id=p_table_id;
  perform set_config('request.jwt.claim.sub',ps.active_user_id::text,true);
  result_data:=public.game_action(p_table_id,action_name);
  perform set_config('request.jwt.claim.sub',coalesce(old_claim,''),true);
  if (action_name in ('stand','close') or result_data->>'status'='settled') then
    select * into priv from public.table_private_state where table_id=p_table_id for update;
    auto_hands:=coalesce(priv.game_state->'auto_hands','{}'::jsonb);
    auto_count:=coalesce((auto_hands->>ps.active_user_id::text)::integer,0)+1;
    auto_hands:=jsonb_set(auto_hands,array[ps.active_user_id::text],to_jsonb(auto_count),true);
    update public.table_private_state
      set game_state=(game_state-'auto_advance_in_progress')||jsonb_build_object('auto_hands',auto_hands),
          updated_at=now()
      where table_id=p_table_id;
  else
    update public.table_private_state
      set game_state=game_state-'auto_advance_in_progress',updated_at=now()
      where table_id=p_table_id;
  end if;
  return jsonb_build_object('advanced',true,'action',action_name,'result',result_data);
exception when others then
  perform set_config('request.jwt.claim.sub',coalesce(old_claim,''),true);
  raise;
end;
$$;
revoke all on function public.game_auto_advance(integer) from public;
grant execute on function public.game_auto_advance(integer) to authenticated;


-- Presence heartbeat: seats expire after 2 minutes without a heartbeat.
alter table public.table_seats add column if not exists last_seen_at timestamptz;
update public.table_seats set last_seen_at=coalesce(last_seen_at,joined_at,now()) where last_seen_at is null;
alter table public.table_seats alter column last_seen_at set default now();
alter table public.table_seats alter column last_seen_at set not null;
create index if not exists table_seats_last_seen_idx on public.table_seats(last_seen_at);

create or replace function public.game_presence_heartbeat(p_table_id integer)
returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid();
begin
  if uid is null then raise exception 'login_required'; end if;
  update public.table_seats set last_seen_at=now()
   where table_id=p_table_id and user_id=uid;
  if not found then return jsonb_build_object('ok',false,'seated',false); end if;
  return jsonb_build_object('ok',true,'seated',true,'last_seen_at',now());
end;
$$;
revoke all on function public.game_presence_heartbeat(integer) from public;
grant execute on function public.game_presence_heartbeat(integer) to authenticated;

create or replace function public.game_cleanup_stale_players()
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  caller uuid:=auth.uid();
  stale record;
  old_claim text;
  removed_count integer:=0;
  cleanup_result jsonb;
begin
  if caller is null then raise exception 'login_required'; end if;
  for stale in
    select table_id,user_id from public.table_seats
     where last_seen_at<=now()-interval '2 minutes'
     order by last_seen_at asc limit 100
     for update skip locked
  loop
    old_claim:=current_setting('request.jwt.claim.sub',true);
    perform set_config('request.jwt.claim.sub',stale.user_id::text,true);
    cleanup_result:=public.game_kick_paused_player(stale.table_id);
    perform set_config('request.jwt.claim.sub',coalesce(old_claim,''),true);
    if coalesce((cleanup_result->>'ok')::boolean,false) then
      removed_count:=removed_count+1;
    end if;
  end loop;
  return jsonb_build_object('ok',true,'removed',removed_count);
exception when others then
  perform set_config('request.jwt.claim.sub',coalesce(old_claim,''),true);
  raise;
end;
$$;
revoke all on function public.game_cleanup_stale_players() from public;
grant execute on function public.game_cleanup_stale_players() to authenticated;
