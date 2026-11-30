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
