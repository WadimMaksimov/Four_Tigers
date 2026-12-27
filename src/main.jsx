import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { createClient } from "@supabase/supabase-js";
import {
  Asterisk,
  BookOpen,
  Clock3,
  Flame,
  History,
  LogOut,
  Plus,
  RefreshCw,
  Shield,
  Shuffle,
  Users,
  Trophy,
  Play,
  Check,
  Eye,
  LockKeyhole,
} from "lucide-react";
import "./style.css";
const url = import.meta.env.VITE_SUPABASE_URL,
  key = import.meta.env.VITE_SUPABASE_ANON_KEY,
  sb = url && key ? createClient(url, key) : null;
const cats = [
  "Этика и философия",
  "Абсурд и юмор",
  "Личные вопросы",
  "Экономика и бизнес",
  "Эмиграция и страны",
  "Психология и отношения",
  "Общество и политика",
  "Наука и исследования",
];
function App() {
  const [session, S] = useState(null),
    [profile, P] = useState(null),
    [tab, T] = useState("roulette"),
    [email, E] = useState(""),
    [password, W] = useState(""),
    [error, X] = useState(""),
    [loading, L] = useState(false),
    [meeting, M] = useState(null),
    [members, Q] = useState([]),
    [topics, U] = useState([]),
    [topic, H] = useState(null),
    [seconds, D] = useState(0),
    [running, R] = useState(false),
    [rating, G] = useState(0),
    [thought, F] = useState(""),
    [mission, N] = useState(null),
    [history, J] = useState([]),
    [notice, Z] = useState(""), [accusations, setAccusations] = useState([]), [target, setTarget] = useState(""), [guess, setGuess] = useState("");
  const [roster,setRoster]=useState([]), [online,setOnline]=useState([]), [eligible,setEligible]=useState([]);
  const [myMissions,setMyMissions]=useState([]), [confirmEnd,setConfirmEnd]=useState(false), [syncError,setSyncError]=useState("");
  const [outgoing,setOutgoing]=useState([]), [ready,setReady]=useState(false);
  const [review,setReview]=useState([]), [ranking,setRanking]=useState([]);
  const reviewing=meeting?.status==="review";
  const userId=session?.user.id;
  const me=members.find(x=>x.user_id===userId);
  const joined=!!me;
  const incoming=accusations.filter(a=>a.status==="pending");
  const awaiting=outgoing.some(a=>a.status==="pending");
  const currentSuspected=incoming.some(a=>a.mission_id===mission?.id);
  const replaced=myMissions.some(m=>m.replacements>0);
  const available=members.filter(x=>x.user_id!==userId && eligible.includes(x.user_id));
  const requestSeq=useRef(0), activeUser=useRef(userId), busy=useRef(false), currentMeeting=useRef(null);
  activeUser.current=userId;
  const unwrap=({data,error})=>{if(error)throw error;return data;};
  useEffect(()=>{
    if(!userId || !sb) {setOnline([]);setRoster([]);return;}
    let alive=true;
    sb.from("profiles").select("id,display_name").eq("is_member",true).then(({data})=>{if(alive)setRoster(data||[]);});
    const ch=sb.channel("four-tigers-presence",{config:{presence:{key:session.user.id}}});
    ch.on("presence",{event:"sync"},()=>{if(alive)setOnline(Object.keys(ch.presenceState()));}).subscribe(status=>{if(status==="SUBSCRIBED")ch.track({online:true});});
    return ()=>{alive=false;sb.removeChannel(ch);};
  },[userId]);
  useEffect(() => {
    if (!sb) return;
    sb.auth.getSession().then(({ data }) => S(data.session));
    const {
      data: { subscription },
    } = sb.auth.onAuthStateChange((_e, s) => S(s));
    return () => subscription.unsubscribe();
  }, []);
  useEffect(() => {
    requestSeq.current++;
    currentMeeting.current=null;
    M(null); Q([]); N(null); U([]); J([]); P(null); H(null); R(false);
    setMyMissions([]); setAccusations([]); setOutgoing([]); setEligible([]);
    setTarget(""); setGuess(""); setConfirmEnd(false); setReview([]); setRanking([]); setReady(false); setSyncError("");
    if (!userId || !sb) return;
    let alive=true;
    sb.from("profiles").select("*").eq("id",userId).maybeSingle().then(({data,error})=>{
      if(alive){if(error)setSyncError(error.message);else P(data);}
    });
    refresh();
    const channel=sb.channel("game-sync-"+userId)
      .on("postgres_changes",{event:"*",schema:"public",table:"meetings"},()=>refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"meeting_members"},()=>refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"meeting_topics"},()=>refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"secret_missions",filter:"user_id=eq."+userId},()=>refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"accusations"},()=>refresh())
      .subscribe();
    const timer=setInterval(()=>refresh(),3500);
    const onVisible=()=>{if(document.visibilityState==="visible")refresh();};
    document.addEventListener("visibilitychange",onVisible);
    return ()=>{alive=false;requestSeq.current++;clearInterval(timer);document.removeEventListener("visibilitychange",onVisible);sb.removeChannel(channel);};
  },[userId]);

  async function refresh() {
    if (!sb || !userId) return;
    const seq=++requestSeq.current;
    const stillCurrent=()=>seq===requestSeq.current && activeUser.current===userId;
    try{
      const m=unwrap(await sb.from("meetings").select("*").in("status",["active","review"]).order("created_at",{ascending:false}).limit(1).maybeSingle());
      let mem=[], mis=[], candidates=[], ac=[], sent=[], t=[], rv=[];
      const profiles=unwrap(await sb.from("profiles").select("id,display_name"));
      const names=new Map(profiles.map(p=>[p.id,p.display_name]));
      const withNames=rows=>rows.map(x=>({...x,profiles:{display_name:names.get(x.user_id)||x.guest_name||"Участник"}}));
      if(m){
        mem=withNames(unwrap(await sb.from("meeting_members").select("*").eq("meeting_id",m.id)));
        if(m.status==="review"){
          if(mem.some(x=>x.user_id===userId))rv=unwrap(await sb.rpc("get_mission_review",{p_meeting:m.id}));
        }else{
        [mis,candidates,ac,sent]= (await Promise.all([
          sb.from("secret_missions").select("*").eq("meeting_id",m.id).eq("user_id",userId).order("slot"),
          sb.rpc("active_mission_players",{p_meeting:m.id}),
          sb.from("accusations").select("*").eq("meeting_id",m.id).eq("target_id",userId).eq("status","pending").order("created_at"),
          sb.from("accusations").select("*").eq("meeting_id",m.id).eq("accuser_id",userId).order("created_at",{ascending:false}).limit(10)
        ])).map(unwrap);
        if(mem.some(x=>x.user_id===userId)){
          const used=unwrap(await sb.from("meeting_topics").select("topic_id").eq("meeting_id",m.id));
          const ids=used.map(x=>x.topic_id);
          let query=sb.from("topics").select("*").eq("active",true).limit(240);
          if(ids.length)query=query.not("id","in","("+ids.join(",")+")");
          t=unwrap(await query);
        }
        }
      }
      const [rawHistory,clubRanking]=(await Promise.all([
        sb.from("meetings").select("*,meeting_members(id,user_id,guest_name,points,confirmed_missions,failed_missions,exposed_missions,successful_accusations,review_stats_available)").eq("status","ended").order("ended_at",{ascending:false}),
        sb.rpc("get_club_ranking")
      ])).map(unwrap);
      const h=rawHistory.map(x=>({...x,meeting_members:withNames(x.meeting_members||[])}));
      if(!stillCurrent())return;
      if(currentMeeting.current && currentMeeting.current!==m?.id){
        H(null); R(false); D(0); G(0); F(""); setConfirmEnd(false); setTarget("");setGuess("");
        if(!m)T("archive");
      }
      if(m?.status==="review"){
        H(null);R(false);setConfirmEnd(false);setTarget("");setGuess("");
      }
      currentMeeting.current=m?.id||null;
      setReview(rv||[]);setRanking(clubRanking||[]);
      M(m);Q(mem||[]);N(mis.find(x=>x.status==="active")||null);setMyMissions(mis);
      setEligible(candidates.map(x=>x.user_id));setAccusations(ac);setOutgoing(sent);U(t);J(h);
      setSyncError("");setReady(true);
    }catch(e){if(stillCurrent()){
      if(e.message==="Итоги пока недоступны или уже закрыты"){setReview([]);M(null);T("archive");}
      setSyncError(e.message||"Не удалось обновить игру");setReady(true);
    }}
  }
  useEffect(() => {
    if (!running) return;
    const i = setInterval(() => D((x) => x + 1), 1000);
    return () => clearInterval(i);
  }, [running]);
  async function act(fn) {
    if(busy.current)return;busy.current=true;
    try {
      L(true);
      X("");
      await fn();
    } catch (e) {
      X(e.message || "Что-то пошло не так");
    } finally {
      L(false);busy.current=false;
    }
  }
  const login = () =>
    act(async () => {
      let { error } = await sb.auth.signInWithPassword({ email, password });
      if (error) throw error;
    });
  const start = () =>
    act(async () => {
      let { data, error } = await sb.rpc("start_meeting");
      if (error) throw error;
      await refresh();
    });
  const join = () => act(async()=>{const {error}=await sb.rpc("join_meeting",{p_meeting:meeting.id});if(error)throw error;await refresh();});
  const end=()=>act(async()=>{
    unwrap(await sb.rpc("begin_mission_review",{p_meeting:meeting.id}));
    setConfirmEnd(false); H(null); R(false);
    await refresh();toast("Подведение итогов началось. Миссии раскрыты.");
  });
  const vote=(id,approved)=>act(async()=>{
    const ended=unwrap(await sb.rpc("vote_mission",{p_mission:id,p_approved:approved}));
    if(ended){setReview([]);M(null);T("archive");}
    await refresh();toast(ended?"Вечер завершён. Баллы начислены.":"Голос принят");
  });
  const finishReview=()=>act(async()=>{
    unwrap(await sb.rpc("finish_mission_review",{p_meeting:meeting.id}));
    setReview([]);M(null);T("archive");
    await refresh();toast("Вечер завершён. Баллы начислены.");
  });
  const roll = () =>
    act(async () => {
      if (!topics.length)
        throw Error("Темы закончились — добавьте новые в библиотеке.");
      let t = topics[Math.floor(Math.random() * topics.length)];
      let { error } = await sb.rpc("draw_topic", { p_topic_id: t.id });
      if (error) throw error;
      H(t);
      D(0);
      R(false);
      G(0);
      F("");
      await refresh();
    });
  const saveFeedback = () =>
    act(async () => {
      if (rating < 1 || thought.trim().length < 2)
        throw Error("Поставьте оценку и запишите мысль.");
      let { error } = await sb.rpc("submit_topic_feedback", {
        p_topic_id: topic.id,
        p_rating: rating,
        p_thought: thought.trim(),
      });
      if (error) throw error;
      H(null); R(false);
      await refresh();
      toast("Записано. Результаты откроются в итогах вечера.");
    });
  const assign = () =>
    act(async () => {
      let { error } = await sb.rpc("deal_next_mission");
      if (error) throw error;
      await refresh();
    });
  const toast = (x) => {
    Z(x);
    setTimeout(() => Z(""), 3200);
  };
  if (!sb)
    return (
      <div className="setup">
        <div className="sigil">✳</div>
        <p className="eyebrow">PRIVATE MEMBERS CLUB</p>
        <h1>
          FOUR
          <br />
          TIGERS
        </h1>
        <p>
          Для запуска подключите Supabase и заполните <code>.env</code> по
          образцу <code>.env.example</code>.
        </p>
        <a href="./README.md">Инструкция по настройке →</a>
      </div>
    );
  if (!session)
    return (
      <main className="login">
        <div className="brandmark">✳</div>
        <p className="eyebrow">PRIVATE MEMBERS CLUB</p>
        <h1>
          FOUR
          <br />
          TIGERS
        </h1>
        <p className="muted">Хорошая компания. Сомнительные идеи.</p>
        <div className="form">
          <label>
            Электронная почта
            <input
              type="email"
              value={email}
              onChange={(e) => E(e.target.value)}
              placeholder="name@example.com"
            />
          </label>
          <label>
            Пароль
            <input
              type="password"
              value={password}
              onChange={(e) => W(e.target.value)}
              placeholder="••••••••"
              onKeyDown={(e) => e.key === "Enter" && login()}
            />
          </label>
          {error && <p className="error">{error}</p>}
          <button className="primary full" disabled={loading} onClick={login}>
            Войти в клуб <LockKeyhole size={16} />
          </button>
          <p className="hint">
            Учетные записи создаются администратором клуба.
          </p>
        </div>
      </main>
    );
  return (
    <div className="app">
      <header>
        <div className="brand">
          <span>✳</span>
          <div>
            <b>FOUR TIGERS</b>
            <small>{profile?.display_name || "PRIVATE MEMBERS CLUB"}</small>
          </div>
        </div>
        <button
          className="iconbtn"
          onClick={() => sb.auth.signOut()}
          title="Выйти"
        >
          <LogOut size={17} />
        </button>
      </header>
      <main>
        {(error || syncError) && <div className="game-error" role="alert"><strong>{error || "Не удалось синхронизировать игру: "+syncError}</strong><button className="secondary" onClick={()=>{X("");refresh();}}>Обновить</button></div>}
        <section className="hero">
          <div className="hero-meta">
            <span className="live">
              <i /> {reviewing ? "ПОДВЕДЕНИЕ ИТОГОВ" : meeting ? "ВЕЧЕР ИДЕТ" : "КЛУБ ОТКРЫТ"}
            </span>
            <span>
              {new Date().toLocaleDateString("ru-RU", {
                day: "numeric",
                month: "long",
                year: "numeric",
              })}
            </span>
          </div>
          <h1>
            {meeting ? "Вечер клуба" : "Ваш закрытый клуб"}
            <br />
            <em>
              {meeting
                ? `№ ${String(meeting.number || 1).padStart(2, "0")}`
                : "Four Tigers"}
            </em>
          </h1>
          <div className="hero-bottom">
            <span>
              <Users size={15} /> {members.length} / {roster.length} участников
            </span>
            {!meeting ? (
              <button className="primary" disabled={!ready||loading||!!syncError} onClick={start}>
                <Play size={15} /> Начать вечер
              </button>
            ) : (
              reviewing ? <span className="code">Голосование</span> : joined ? <button className="secondary end-button" disabled={loading} onClick={()=>setConfirmEnd(true)}>Подвести итоги</button> : <span className="code">Ожидает подключения</span>
            )}
          </div>
        </section>
        {meeting && !reviewing && joined && confirmEnd && <section className="mission-card end-confirm" role="dialog" aria-label="Подвести итоги"><h3>Начать подведение итогов?</h3><p>Игра остановится для всех. Незавершённые миссии будут провалены, а ожидающие подозрения отменены. Выполненные и разоблачённые миссии откроются всем участникам встречи.</p><div className="actions"><button className="secondary" disabled={loading} onClick={()=>setConfirmEnd(false)}>Отмена</button><button className="primary" disabled={loading} onClick={end}>Раскрыть миссии</button></div></section>}
        <section className="game participants"><div className="section-head"><h2>Участники вечера</h2><span>{roster.filter(p=>online.includes(p.id)).length} онлайн</span></div>
          {roster.map(p=><article className="row" key={p.id}><span className="round">🐯</span><div><b>{p.display_name}</b><small>{members.some(m=>m.user_id===p.id)?"Участвует":"Не присоединился"}</small></div><strong className={online.includes(p.id)?"presence-online":"presence-offline"}>● {online.includes(p.id)?"Онлайн":"Офлайн"}</strong></article>)}
          {meeting && !reviewing && !joined && <button className="primary full" disabled={loading} onClick={join}>Присоединиться к вечеру</button>}
        </section>
        {meeting && !reviewing && incoming.map(a=><section className="mission-card accusation-notice" key={a.id} role="alert"><span className="tag">ПОДОЗРЕНИЕ</span><h3>Тебя подозревают!</h3><p>{members.find(x=>x.user_id===a.accuser_id)?.profiles?.display_name || "Участник"} считает, что твоя миссия:</p><blockquote>{a.guess_text}</blockquote><p>Твоя миссия: {mission?.id===a.mission_id?mission.mission_text:"Загружается..."}</p><div className="actions">{[true,false].map(correct=><button key={String(correct)} className={correct?"primary":"secondary"} disabled={loading} onClick={()=>act(async()=>{unwrap(await sb.rpc("answer_accusation",{p_id:a.id,p_correct:correct}));await refresh();toast(correct?"Миссия раскрыта. Следующее задание доступно, если осталось.":"Подозрение отклонено. Продолжай миссию.");})}>{correct?"Угадал":"Не угадал"}</button>)}</div></section>)}
        {reviewing ? (joined ? <MissionReview missions={review} userId={userId} loading={loading||!!syncError} vote={vote} finish={finishReview}/> : <section className="game"><div className="empty">Подведение итогов уже началось. Голосуют только присоединившиеся к этому вечеру участники.</div></section>) : <>
        <nav className="tabs">
          {[
            ["roulette", "Рулетка"],
            ["missions", "Миссии"],
            ["archive", "Архив"],
            ["ranking", "Рейтинг"],
            ["library", "Библиотека"],
          ].map(([k, l]) => (
            <button
              className={tab === k ? "selected" : ""}
              onClick={() => T(k)}
              key={k}
            >
              {l}
            </button>
          ))}
        </nav>
        {tab === "roulette" && (
          <section className="game">
            <div className="section-head">
              <div>
                <p className="eyebrow">01 / DISCUSSION ROULETTE</p>
                <h2>Рулетка дискуссий</h2>
              </div>
              <Asterisk className="olive" />
            </div>
            {topic ? (
              <div className="topic-card">
                <span className="tag">{topic.category}</span>
                <h3>{topic.body}</h3>
                <div className="timer">
                  <Clock3 size={18} />
                  <strong>
                    {String(Math.floor(seconds / 60)).padStart(2, "0")}:
                    {String(seconds % 60).padStart(2, "0")}
                  </strong>
                </div>
                <div className="actions">
                  <button className="secondary" onClick={() => R(!running)}>
                    {running ? "Пауза" : "Старт таймера"}
                  </button>
                  <button className="secondary" onClick={() => D(seconds + 30)}>
                    +30 сек
                  </button>
                </div>
                <div className="feedback">
                  <label>
                    Оценка темы <span>{rating || "—"} / 10</span>
                  </label>
                  <input
                    type="range"
                    min="1"
                    max="10"
                    value={rating || 1}
                    onChange={(e) => G(+e.target.value)}
                  />
                  <label>Самая интересная мысль</label>
                  <textarea
                    value={thought}
                    onChange={(e) => F(e.target.value)}
                    placeholder="Запишите мысль, к которой захочется вернуться…"
                  />
                  <button className="primary full" onClick={saveFeedback}>
                    Сохранить и завершить <Check size={16} />
                  </button>
                </div>
              </div>
            ) : (
              <div className="roulette-empty">
                <div className="wheel">✳</div>
                <p>
                  {meeting
                    ? "Случайная тема. Обсуждаем обязательно."
                    : "Начните вечер, чтобы крутить рулетку"}
                </p>
                <button
                  className="primary"
                  disabled={!meeting || !joined || loading}
                  onClick={roll}
                >
                  <Shuffle size={16} /> Крутить рулетку
                </button>
              </div>
            )}
          </section>
        )}
        {tab === "missions" && (
          <section className="game">
            <div className="section-head">
              <div>
                <p className="eyebrow">02 / SECRET MISSIONS</p>
                <h2>Тайные миссии</h2>
              </div>
              <Shield className="olive" />
            </div>
            {meeting && joined && <div className="mission-card accusation-form">
              <h3>Подозрение</h3>
              <p>Попытки: <strong>{me.accusation_attempts ?? 3}/3</strong> · Ожидают подтверждения: <strong>{myMissions.filter(m=>m.status==="completed").length}</strong></p>
              {awaiting ? <p>Подозрение отправлено. Ожидаем ответа.</p> : me.accusation_attempts===0 ? <p>Все попытки разоблачения использованы.</p> : (
                <>
                  <label htmlFor="target">Кого подозреваешь?</label>
                  <select id="target" value={available.some(x=>x.user_id===target)?target:""} onChange={e=>setTarget(e.target.value)} disabled={loading||!available.length}><option value="">Выбери участника</option>{available.map(x=><option key={x.user_id} value={x.user_id}>{x.profiles?.display_name || "Участник"}</option>)}</select>
                  {!available.length && <p>У остальных пока нет активных миссий.</p>}
                  <label htmlFor="guess">В чём подозреваешь?</label>
                  <textarea id="guess" maxLength={500} value={guess} onChange={e=>setGuess(e.target.value)} placeholder="Опиши предполагаемую миссию" disabled={loading}/>
                  <button className="primary full" disabled={loading||!available.some(x=>x.user_id===target)||!guess.trim()} onClick={()=>act(async()=>{unwrap(await sb.rpc("submit_accusation",{p_target:target,p_guess:guess.trim()}));setGuess("");setTarget("");await refresh();toast("Подозрение отправлено");})}>Отправить подозрение</button>
                </>
              )}
              {outgoing.filter(a=>a.status!=="pending" && a.guess_text).slice(0,3).map(a=><p className="guess-result" key={a.id}>{members.find(x=>x.user_id===a.target_id)?.profiles?.display_name || "Участник"}: {a.status==="accepted"?"Угадал · +1 после итогов":a.status==="rejected"?"Не угадал · −1 попытка":"Отменено"}</p>)}
            </div>}
            {!meeting ? (
              <div className="empty">
                Начните вечер, чтобы раздать секретные задания.
              </div>
            ) : !joined ? (<div className="empty">Присоединитесь к вечеру, чтобы играть.</div>) : mission ? (
              <div className="mission-card">
                <span className="tag">МИССИЯ {mission.slot} ИЗ 3</span>
                <Eye size={20} />
                <h3>{mission.mission_text || "Ваше задание загружается"}</h3>
                <p>
                  Остальные не увидят задание до раскрытия. Отметка о выполнении защитит миссию от разоблачения. +3 очка будут начислены только после подтверждения большинством в конце встречи.
                </p>
                {currentSuspected && <p className="error">Сначала ответь на подозрение выше.</p>}
                <button
                  className="primary full"
                  disabled={loading||currentSuspected}
                  onClick={() =>
                    act(async () => {
                      let { error } = await sb.rpc("complete_mission", {
                        p_mission_id: mission.id,
                      });
                      if (error) throw error;
                      await refresh();toast("Выполнение отмечено. Ожидает подтверждения в конце встречи.");
                    })
                  }
                >
                  Я выполнил(а) миссию <Check size={16} />
                </button>
                <button
                  className="secondary full replace-button"
                  disabled={loading||currentSuspected||replaced}
                  onClick={() =>
                    act(async () => {
                      let { error } = await sb.rpc("replace_mission", {
                        p_mission_id: mission.id,
                      });
                      if (error) throw error;
                      await refresh();
                    })
                  }
                >
                  {replaced?"Замена уже использована":"Заменить (1 раз за вечер)"} <RefreshCw size={14} />
                </button>
              </div>
            ) : (
              <div className="roulette-empty">
                <div className="wheel">♠</div>
                {myMissions.length>=3 ? <p>Все 3 миссии использованы. Можно продолжать разоблачать остальных, если есть попытки.</p> : <><p>Доступно миссий: {3-myMissions.length} из 3.</p><button className="primary" disabled={loading} onClick={assign}><Flame size={16} /> Получить миссию</button></>}
              </div>
            )}
          </section>
        )}
        {tab === "archive" && (
          <section className="game">
            <Heading
              icon={<History />}
              eyebrow="03 / CLUB ARCHIVE"
              title="История вечеров"
            />
            {history.length ? (
              history.map((h, i) => (
                <details className="archive-card" key={h.id} open={i===0?true:undefined}>
                  <summary>Вечер № {h.number} · {new Date(h.ended_at||h.created_at).toLocaleDateString("ru-RU")} · {h.meeting_members?.length||0} участников</summary>
                  {[...(h.meeting_members||[])].sort((a,b)=>b.points-a.points).map((m,idx)=><article className="row" key={m.id}><span className="round">{1+(h.meeting_members||[]).filter(x=>x.points>m.points).length}</span><div><b>{m.profiles?.display_name||"Участник"}</b>{m.review_stats_available?<Stats item={m}/>:<small>Старые правила · статистика недоступна</small>}</div><strong>{m.points} очков</strong></article>)}
                </details>
              ))
            ) : (
              <div className="empty">История встреч появится здесь.</div>
            )}
          </section>
        )}
        {tab === "ranking" && (
          <section className="game">
            <Heading
              icon={<Trophy />}
              eyebrow="04 / CLUB RANKING"
              title="Рейтинг клуба"
            />
            <p className="muted">Общий рейтинг по всем завершённым встречам. Баллы текущего вечера появятся после итогов.</p>
            {ranking.map((m, i) => (
              <article className="row" key={m.id}>
                <span className="round">{String(1+ranking.filter(x=>x.points>m.points).length).padStart(2,"0")}</span>
                <div>
                  <b>{m.display_name}{m.id===userId?" (вы)":""}</b>
                  <small>Встреч: {m.evenings}</small>
                  <Stats item={m}/>
                  {m.legacy_evenings>0&&<small>Старых встреч без подробной статистики: {m.legacy_evenings}</small>}
                </div>
                <strong>{m.points ?? 0} очков</strong>
              </article>
            ))}
          </section>
        )}
        {tab === "library" && <Library sb={sb} onToast={toast} />}
        </>}
        <footer>
          <span>✳</span>
          <p>
            Четверо за столом.
            <br />
            Мнений — значительно больше.
          </p>
          <small>FOUR TIGERS · EST. 2026</small>
        </footer>
      </main>
      {notice && <div className="toast">{notice}</div>}
    </div>
  );
}
function Stats({item}){
  return <small className="stats-line">Подтверждено: {item.confirmed_missions} · Провалено: {item.failed_missions} · Разоблачено: {item.exposed_missions} · Успешных разоблачений: {item.successful_accusations}</small>;
}
function MissionReview({missions,userId,loading,vote,finish}){
  const completed=missions.filter(m=>m.status==="completed");
  const total=completed.reduce((n,m)=>n+Number(m.required_votes),0);
  const cast=completed.reduce((n,m)=>n+Number(m.cast_votes),0);
  const remaining=completed.filter(m=>m.user_id!==userId&&m.my_vote===null).length;
  return <section className="game review-section">
    <div className="section-head"><h2>Итоги тайных миссий</h2><Trophy className="olive"/></div>
    <p className="muted">Обсудите разоблачённые миссии, затем выполненные. Обладатель каждой выполненной миссии рассказывает, как справился с заданием. Остальные голосуют. При равенстве голосов миссия не засчитывается.</p>
    <div className="review-progress"><b>Голоса: {cast} / {total}</b><span>{remaining ? "Вам осталось: "+remaining : "Ваши голоса не требуются"}</span><progress max={total||1} value={total?cast:1}/></div>
    {!missions.length&&<div className="empty">Нет выполненных или разоблачённых миссий для обсуждения.</div>}
    {missions.map(m=>{
      const exposed=m.status==="revealed", done=Number(m.cast_votes)===Number(m.required_votes), own=m.user_id===userId;
      return <article key={m.id} className="mission-card review-card">
        <div className="review-card-top"><b>{m.owner_name}{own?" (вы)":""}</b><span className={"tag "+(exposed?"exposed-tag":"")}>{exposed?"Разоблачена":"Выполнена"}</span></div>
        <h3>{m.mission_text}</h3>
        {exposed?<p>Разоблачил: <strong>{m.accuser_name||"Участник"}</strong> · +1 очко после итогов. Голосование не проводится.</p>:<>
          <p>Голосов: {m.cast_votes} / {m.required_votes}</p>
          {done?<p className={m.majority?"review-approved":"error"}>{m.majority?"Подтверждена · +3 очка":"Не подтверждена · 0 очков"}</p>:own?<p>Расскажите, как выполнили миссию. Ожидайте голосов остальных.</p>:m.my_vote!==null?<p>Ваш голос: {m.my_vote?"Выполнена":"Не выполнена"}. Ожидаем остальных.</p>:<div className="actions"><button className="primary" disabled={loading} onClick={()=>vote(m.id,true)}>Выполнена</button><button className="secondary" disabled={loading} onClick={()=>vote(m.id,false)}>Не выполнена</button></div>}
        </>}
      </article>;
    })}
    {total===cast ? <button className="primary full" disabled={loading} onClick={finish}>Завершить обсуждение и начислить баллы</button>:<p className="muted">После последнего голоса вечер завершится автоматически, а миссии исчезнут. Если участник вышел, ему нужно вернуться и проголосовать.</p>}
  </section>;
}
function Heading({ icon, eyebrow, title }) {
  return (
    <div className="section-head">
      <div>
        <p className="eyebrow">{eyebrow}</p>
        <h2>{title}</h2>
      </div>
      <span className="olive">{icon}</span>
    </div>
  );
}
function Library({ sb, onToast }) {
  const [items, I] = useState([]),
    [kind, K] = useState("topics"),
    [cat, C] = useState("Этика и философия"),
    [text, Q] = useState("");
  useEffect(() => {
    sb.from(kind)
      .select("*")
      .order("created_at", { ascending: false })
      .limit(25)
      .then(({ data }) => I(data || []));
  }, [kind]);
  return (
    <section className="game">
      <Heading
        icon={<BookOpen />}
        eyebrow="05 / CLUB LIBRARY"
        title="Библиотека"
      />
      <div className="switch">
        <button
          className={kind === "topics" ? "active" : ""}
          onClick={() => K("topics")}
        >
          Темы
        </button>
        <button
          className={kind === "missions" ? "active" : ""}
          onClick={() => K("missions")}
        >
          Миссии
        </button>
      </div>
      {kind === "topics" && (
        <select value={cat} onChange={(e) => C(e.target.value)}>
          {cats.map((c) => (
            <option key={c}>{c}</option>
          ))}
        </select>
      )}
      <div className="addline">
        <input
          value={text}
          onChange={(e) => Q(e.target.value)}
          placeholder={
            kind === "topics"
              ? "Добавить тему для обсуждения"
              : "Добавить тайную миссию"
          }
        />
        <button
          className="primary"
          onClick={async () => {
            if (!text.trim()) return;
            let row =
              kind === "topics"
                ? {
                    body: text.trim(),
                    category: cat,
                    created_by: (await sb.auth.getUser()).data.user.id,
                    custom: true,
                  }
                : {
                    body: text.trim(),
                    category: "Авторская",
                    created_by: (await sb.auth.getUser()).data.user.id,
                    custom: true,
                  };
            let { error } = await sb.from(kind).insert(row);
            if (error) onToast(error.message);
            else {
              Q("");
              let { data } = await sb
                .from(kind)
                .select("*")
                .order("created_at", { ascending: false })
                .limit(25);
              I(data || []);
              onToast("Добавлено в библиотеку");
            }
          }}
        >
          <Plus size={16} />
        </button>
      </div>
      {items.map((x) => (
        <article className="library-item" key={x.id}>
          {kind === "topics" && <small>{x.category}</small>}
          {x.body || x.text}
        </article>
      ))}
      <p className="hint">
        Предложенная база: 240 тем и 180 миссий. Ее наполнение запускается
        скриптом после миграций.
      </p>
    </section>
  );
}
createRoot(document.getElementById("root")).render(<App />);
