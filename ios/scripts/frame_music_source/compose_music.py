#!/usr/bin/env python3
"""Original instrumental cue renderer. No external samples or recordings."""
import concurrent.futures as cf, hashlib, json, math, re, subprocess, sys, shutil
from pathlib import Path
import numpy as np
from scipy.signal import butter,sosfilt
SR=32000
LANGS='ko en ja zh-Hans es fr de'.split()
# Five different arrangements per category; each title is Korean / English / Japanese.
DATA='''vlog|브이로그|Vlog|Vlog|日常记录|Videoblog|Vlog|Vlog
햇살과 토스트/Toast in the Sun/日差しとトースト;92 4 guitar rhodes upright brush major sync
작은 산책/Little Walk/小さな散歩;108 4 piano guitar upright folk pop finger
일요일 아침/Sunday Morning/日曜の朝;78 4 rhodes pad round lofi soul space
도시의 오후/City Afternoon/街の午後;115 4 vibes rhodes electric funk jazz answer
오늘의 기록/Today's Pages/今日の記録;100 3 guitar piano upright waltz folk lyric
acoustic|어쿠스틱|Acoustic|アコースティック|原声|Acústica|Acoustique|Akustik
나무 그늘/Under the Trees/木陰;86 4 guitar guitar upright none folk finger
바람과 리넨/Wind and Linen/風とリネン;105 6 guitar mandolin upright folk mix arp
작은 정원/Little Garden/小さな庭;120 4 mandolin guitar upright folk pop answer
숲속의 집/House in the Woods/森の家;70 3 piano guitar cello none minor lyric
노을길/Golden Footpath/夕暮れの小道;99 4 guitar piano upright brush major sync
travel|여행|Travel|旅|旅行|Viaje|Voyage|Reise
해안 도로/Coastal Drive/海岸道路;118 4 guitar rhodes electric disco mix hook
첫차/First Train/始発列車;126 4 pluck piano round house pop arp
낯선 골목/Unknown Streets/知らない路地;97 4 mallet guitar upright latin dorian sync
산 너머/Beyond the Hills/丘の向こう;84 6 flute strings cello tom folk lyric
파란 지도/Blue Map/青い地図;112 4 rhodes guitar electric break soul answer
calm|힐링·잔잔함|Calm|癒し|舒缓|Calma|Calme|Ruhe
고요한 수면/Still Water/静かな水面;58 4 piano pad cello none major space
달빛 정원/Moon Garden/月の庭;64 3 harp strings none none lydian arp
창가의 비/Rain at the Window/窓辺の雨;72 4 rhodes pad none none dorian space
빈 해변/Empty Beach/誰もいない浜辺;76 6 guitar strings cello none folk finger
새벽 안개/Morning Mist/朝霧;60 4 flute harp none none minor lyric
emotional|감성·추억|Emotional|感動・思い出|情感回忆|Emocional|Émotion|Emotion
오래된 편지/Old Letter/古い手紙;67 4 piano strings cello none minor lyric
그해 여름/That Summer/あの夏;92 6 guitar piano cello brush folk finger
멀어진 시간/Time Away/遠ざかる時間;78 4 cello piano cello none lament space
다시 만나는 날/Meet Again/再会の日;88 4 piano strings upright soft pop hook
빛바랜 사진/Faded Photograph/色あせた写真;72 3 rhodes strings cello none soul arp
cinematic|시네마틱|Cinematic|シネマティック|电影感|Cinemática|Cinématique|Filmisch
수평선 너머/Over the Horizon/水平線の彼方;98 4 horn strings cello tom minor ost
눈 덮인 정상/Snowbound Peak/雪の頂;76 6 strings piano cello tom lament lyric
새로운 세계/New World/新世界;124 4 horn strings cello epic pop hook
별의 항해/Star Passage/星の航海;80 4 harp pad cello none lydian arp
마지막 장면/Final Scene/最後のシーン;64 3 cello strings cello none minor space
cute|귀여움·밝음|Cute|かわいい|可爱|Tierno|Mignon|Niedlich
작은 발자국/Tiny Footsteps/小さな足跡;124 4 mallet pizz upright brush pop answer
고양이 소동/Cat Caper/猫のいたずら;138 4 pizz piano upright swing mix stacc
종이배/Paper Boat/紙の舟;102 3 harp guitar none waltz folk arp
과자 가게/Cookie Shop/お菓子屋;116 4 vibes mandolin upright folk major sync
솜구름/Cotton Cloud/綿雲;86 6 mallet pad none soft lydian lyric
energetic|쇼츠·운동|Energy|ショート・運動|活力运动|Energía|Énergie|Energie
속도를 높여/Shift Up/加速;148 4 saw pluck sub edm minor hook
한계 돌파/Break the Limit/限界突破;166 4 saw pad sub dnb dorian ost
심박수/Heartbeat/心拍;128 4 pluck saw sub house pop sync
스프린트/Sprint/スプリント;104 4 guitar organ electric break mix riff
정상까지/To the Top/頂上へ;136 4 horn saw sub epic minor answer
groove|그루브|Groove|グルーヴ|律动|Groove|Groove|Groove
밤의 산책/Night Walk/夜の散歩;112 4 rhodes guitar electric funk soul sync
미러볼/Mirror Ball/ミラーボール;120 4 strings rhodes electric disco major hook
작은 파티/Small Party/小さなパーティー;103 4 organ guitar electric latin mix answer
골목의 리듬/Alley Rhythm/路地のリズム;96 4 vibes rhodes electric break dorian stacc
네온 재킷/Neon Jacket/ネオンのジャケット;116 4 pluck organ electric house soul riff
technology|테크·디지털|Technology|テクノロジー|科技|Tecnología|Technologie|Technik
유리 회로/Glass Circuit/ガラス回路;110 4 pluck pad sub minimal dorian ost
푸른 신호/Blue Signal/青い信号;124 4 saw pluck sub house minor arp
데이터의 흐름/Data Flow/データの流れ;96 5 mallet pad round minimal lydian sync
궤도/Orbit/軌道;82 4 pad pluck sub none minor space
미래 도로/Future Avenue/未来の道路;132 4 pluck saw sub edm mix hook
tension|긴장·미스터리|Suspense|サスペンス|悬疑|Suspenso|Suspense|Spannung
닫힌 문/Closed Door/閉ざされた扉;74 4 cello pizz cello tom dark ost
발자국/Footsteps/足音;100 5 pizz mallet sub minimal dark stacc
숨은 단서/Hidden Clue/隠れた手掛かり;90 4 piano pad cello none minor space
미지의 방/Unknown Room/未知の部屋;60 3 harp strings cello none dark arp
추격/Pursuit/追跡;142 4 strings pizz cello epic minor riff
corporate|소개·홍보|Presentation|紹介・PR|宣传展示|Presentación|Présentation|Präsentation
명료한 시작/Clear Start/明快な始まり;108 4 piano pluck round soft pop hook
한 걸음/One Step/一歩;100 4 guitar piano electric folk major finger
좋은 아이디어/Good Idea/いいアイデア;120 4 mallet rhodes electric house lydian answer
함께 만드는 내일/Tomorrow Together/共に作る明日;96 6 strings piano cello soft folk lyric
새로운 방향/New Direction/新しい方向;112 4 pluck pad round minimal soul sync
jazz|재즈·라운지|Jazz|ジャズ|爵士|Jazz|Jazz|Jazz
새벽 카페/After Hours Café/深夜のカフェ;92 4 piano rhodes upright swing jazz answer
파란 잔/Blue Glass/青いグラス;76 4 vibes piano upright brush blues sync
테라스/Terrace/テラス;116 4 guitar rhodes upright latin jazz finger
오후 세 시/Three PM/午後三時;132 4 organ guitar upright swing blues riff
느린 대화/Slow Conversation/ゆっくりした会話;62 3 piano strings upright brush jazz lyric
hiphop|힙합·비트|Hip-hop|ヒップホップ|嘻哈|Hip-hop|Hip-hop|Hip-Hop
비 오는 블록/Rainy Block/雨の街区;82 4 rhodes pad sub lofi soul sync
지하철 막차/Last Metro/終電;90 4 piano pluck sub trap minor stacc
거리의 불빛/Street Lights/街灯;98 4 guitar rhodes electric break dorian riff
밤 두 시/Two AM/午前二時;70 4 vibes pad sub trap major space
벽화/Wall Painting/壁画;106 4 organ piano electric break blues answer
rock|록·밴드|Rock|ロック|摇滚|Rock|Rock|Rock
여름 고속도로/Summer Highway/夏の高速道路;132 4 guitar organ electric rock mix riff
파도/Breaking Waves/砕ける波;152 4 dist guitar electric rock minor hook
차고 밴드/Garage Days/ガレージの日々;112 4 dist organ electric break blues answer
먼지와 햇빛/Dust and Sun/埃と日差し;94 6 guitar guitar electric rock folk finger
다시 일어나/Rise Again/立ち上がれ;125 4 dist strings electric epic pop riff
classical|클래식·실내악|Classical|クラシック|古典|Clásica|Classique|Klassik
작은 왈츠/Little Waltz/小さなワルツ;105 3 piano strings cello none folk lyric
실내의 빛/Chamber Light/室内の光;82 4 strings harp cello none folk counter
은빛 미뉴에트/Silver Minuet/銀のメヌエット;112 3 harp pizz cello none major stacc
겨울 독주/Winter Solo/冬の独奏;66 4 piano piano none none lament arp
새벽 소나타/Dawn Sonata/夜明けのソナタ;122 6 flute strings cello none mix answer
romantic|로맨틱|Romantic|ロマンチック|浪漫|Romántica|Romantique|Romantik
손을 잡고/Hand in Hand/手をつないで;80 4 piano guitar cello brush major lyric
꽃잎/Petals/花びら;92 3 harp strings cello none folk arp
따뜻한 순간/Warm Moment/温かな瞬間;106 4 guitar rhodes upright latin soul finger
별빛 아래/Under Starlight/星明かりの下;64 6 cello piano cello none folk space
우리의 계절/Our Season/二人の季節;88 4 strings piano upright soft pop hook
documentary|다큐멘터리|Documentary|ドキュメンタリー|纪录片|Documental|Documentaire|Dokumentation
지구의 숨결/Earth Breath/地球の息吹;80 4 flute pad cello none dorian space
오래된 도시/Ancient City/古い街;104 5 mandolin pizz cello tom mix ost
숲의 이야기/Forest Story/森の物語;96 6 harp guitar none soft lydian finger
인간의 시간/Human Time/人間の時間;76 4 piano strings cello none minor lyric
바다의 흐름/Ocean Current/海流;110 4 mallet pad round minimal major counter
comedy|코미디|Comedy|コミカル|喜剧|Comedia|Comédie|Komödie
몰래 한 걸음/Sneaky Step/こっそり一歩;118 4 pizz mallet upright swing dark stacc
엉뚱한 행진/Silly March/おかしな行進;132 4 horn pizz upright folk mix answer
장난감 상자/Toy Box/おもちゃ箱;106 3 mallet piano upright waltz lydian sync
작은 실수/Little Mishap/小さな失敗;144 4 organ guitar upright break blues riff
뒤뚱뒤뚱/Waddle/よちよち;92 6 pizz mandolin upright brush folk stacc
seasonal|계절·행사|Seasonal|季節・イベント|季节节庆|Estacional|Saisonnier|Saisonal
봄의 문/Spring Door/春の扉;110 4 flute guitar upright folk lydian lyric
여름 소풍/Summer Picnic/夏のピクニック;124 4 mandolin rhodes electric latin mix sync
가을 엽서/Autumn Postcard/秋の絵葉書;78 3 piano guitar cello brush major finger
첫눈/First Snow/初雪;68 6 mallet strings cello none folk arp
축제의 밤/Festival Night/祭りの夜;136 4 horn organ electric disco pop hook'''
HARM={'major':([0,2,4,5,7,9,11],[(0,2,1,4),(3,2,1,0),(0,5,3,4)]),'pop':([0,2,4,5,7,9,11],[(0,4,5,3),(5,3,0,4),(0,5,1,4)]),'folk':([0,2,4,5,7,9,11],[(0,3,0,4),(0,1,3,4),(0,4,3,0)]),'soul':([0,2,3,5,7,9,10],[(0,3,1,4),(0,5,3,0),(1,4,0,3)]),'jazz':([0,2,4,5,7,9,11],[(1,4,0,5),(0,5,1,4),(3,6,2,5,1,4,0,0)]),'blues':([0,2,4,5,7,9,10],[(0,0,3,0,4,3,0,4),(0,3,0,0,3,3,0,0,4,3,0,4)]),'mix':([0,2,4,5,7,9,10],[(0,6,3,0),(0,3,6,3),(0,1,6,3)]),'minor':([0,2,3,5,7,8,10],[(0,5,2,6),(0,3,5,4),(0,6,5,3)]),'dorian':([0,2,3,5,7,9,10],[(0,3,0,6),(0,1,3,0),(0,5,3,6)]),'lament':([0,2,3,5,7,8,10],[(0,6,5,4),(0,2,5,4),(0,3,6,2,5,1,4,0)]),'lydian':([0,2,4,6,7,9,11],[(0,1,0,4),(0,4,1,0),(0,2,1,5)]),'dark':([0,1,3,5,6,8,10],[(0,1,0,5),(0,4,1,0),(0,0,1,4)])}
P={'piano':([1,.62,.33,.23,.14,.09,.05],1.5,.006),'guitar':([1,.63,.25,.19,.14,.07,.04],2.8,.004),'mandolin':([1,.53,.39,.22,.1,.08],4.1,.004),'pizz':([1,.47,.33,.16,.07],5.2,.006),'harp':([1,.49,.29,.14,.1,.06],1.6,.008),'pluck':([1,.45,.25,.12,.08,.04],2,.008),'upright':([1,.48,.25,.13,.05],1.2,.009),'electric':([1,.57,.28,.16,.05],.8,.009)}
S={'strings':([1,.54,.38,.27,.18,.12,.09,.06],.12),'cello':([1,.62,.43,.23,.19,.12,.08],.075),'pad':([1,.25,.07],.24),'organ':([1,.65,.3,.35,.13,.08,.12],.018),'saw':([1,.48,.29,.23,.16,.13,.1,.08,.07],.025),'dist':([1,.6,.35,.25,.14,.1],.009),'sub':([1,.13],.016),'round':([1,.28,.08],.014)}
def tone(kind,mid,dur,rng):
 n=max(32,int(dur*SR));t=np.arange(n,dtype=np.float32)/SR;f=440*2**((mid-69)/12);p=2*np.pi*f*t;a=np.zeros(n,np.float32)
 if kind in P:
  weights,decay,atk=P[kind]
  for k,w in enumerate(weights,1):
   if k*f>SR*.43:break
   a+=w*np.sin(p*k*(1+.0004*(k-1) if kind=='piano' else 1)+rng.uniform(-.16,.16))*np.exp(-t*decay*(1+.5*(k-1)))
  if kind in ('guitar','mandolin','piano'):a+=.18*np.sin(p*1.002)*np.exp(-t*decay)+.025*rng.normal(size=n)*np.exp(-t*70)
 elif kind in S:
  weights,atk=S[kind]
  for k,w in enumerate(weights,1):
   if k*f>SR*.43:break
   a+=w*np.sin(p*k+.14*np.sin(t*29)*(1-np.exp(-t*4)))
  if kind in ('strings','cello','pad','saw'):a+=.35*np.sin(p*1.003)+.25*np.sin(p*.997)
  if kind=='dist':a=np.tanh(2.5*a)
 elif kind=='rhodes':a=(np.sin(p+(.95*np.exp(-t*5)+.17)*np.sin(p*2))+.18*np.sin(p*.999))*np.exp(-t*1.4);atk=.012
 elif kind=='vibes':a=(np.sin(p)+.23*np.sin(p*3.98)*np.exp(-t*6)+.08*np.sin(p*9.2)*np.exp(-t*20))*np.exp(-t*1.7)*(1+.08*np.sin(t*29));atk=.007
 elif kind=='mallet':a=(np.sin(p)+.32*np.sin(p*4.01)*np.exp(-t*11)+.12*np.sin(p*9.1)*np.exp(-t*23))*np.exp(-t*4.4);atk=.004
 elif kind=='flute':a=np.sin(p+.13*np.sin(t*29))+.19*np.sin(p*2)+.04*rng.normal(size=n);atk=.065
 elif kind=='horn':a=np.sin(p+(.5+.38*np.minimum(1,t*9))*np.sin(p))+.2*np.sin(p*3);atk=.065
 else:raise ValueError(kind)
 env=np.minimum(1,t/atk);rel=min(n//2,int(SR*(.14 if kind in ('strings','cello','pad','flute','horn') else .05)));env[-rel:]*=np.linspace(1,0,rel);a*=env;return (a/max(.8,float(np.max(np.abs(a))))).astype(np.float32)
def drum(kind,rng):
 t=np.arange(int(SR*{'k':.32,'s':.23,'h':.075,'o':.29,'b':.18,'t':.42,'c':.22,'x':.1,'r':.42}[kind]),dtype=np.float32)/SR;noise=rng.normal(size=len(t)).astype(np.float32);hp=np.diff(noise,prepend=0)*.5
 if kind=='k':a=np.sin(2*np.pi*(48*t+44*(1-np.exp(-t*40))/40))*np.exp(-t*13)+.06*hp*np.exp(-t*90)
 elif kind=='t':a=(np.sin(2*np.pi*(80*t+50*(1-np.exp(-t*28))/28))+.2*np.sin(2*np.pi*134*t))*np.exp(-t*8)
 elif kind=='s':a=.63*hp*np.exp(-t*20)+.38*np.sin(2*np.pi*175*t)*np.exp(-t*27)
 elif kind=='c':a=.55*hp*(np.exp(-t*25)+.65*np.exp(-np.abs(t-.013)*130)+.48*np.exp(-np.abs(t-.026)*125))
 elif kind in 'bx':a=.55*hp*np.exp(-t*25)*(1-np.exp(-t*70))
 else:a=(.5*hp+.05*sum(np.sin(2*np.pi*f*t) for f in (3911,4933,6287,7823,9311)))*np.exp(-t*{'h':55,'o':14,'r':8}[kind])
 a*=np.minimum(1,t/.0015);a[-100:]*=np.linspace(1,0,100);return (a/max(.85,np.max(np.abs(a)))).astype(np.float32)
G={'brush':'k:0,2.5 b:1,3 r:0,.67,1,1.67,2,2.67,3,3.67','folk':'k:0,2 c:1,3 x:.5,1.5,2.5,3.5','lofi':'k:0,1.75,2.5 s:1,3 h:0,.58,1,1.58,2,2.58,3,3.58','funk':'k:0,.75,2,2.75 s:1,3 h:0,.5,1,1.5,2,2.5,3,3.5 o:3.5','disco':'k:0,1,2,3 c:1,3 o:.5,1.5,2.5,3.5','house':'k:0,1,2,3 c:1,3 h:.5,1.5,2.5,3.5 o:1.5,3.5','latin':'k:0,1.5,2.5 c:1,2.5,3.5 x:0,.5,1,1.5,2,2.5,3,3.5','tom':'t:0,2.5 k:0 r:3.5','break':'k:0,1.5,2.75 s:1,3 h:0,.5,1.5,2,2.5,3.5','soft':'k:0,2 b:1,3 x:.5,2.5','swing':'k:0,2 b:1,3 r:0,1,1.67,2,3,3.67','edm':'k:0,1,2,3 c:1,3 h:0,.25,.5,.75,1.5,2,2.5,3.5 o:.5,2.5','dnb':'k:0,2.5 s:1,3 h:0,.5,1,1.5,2,2.5,3,3.5','epic':'k:0,2 t:0,1.5,2.75,3.5 s:3','minimal':'k:0,2.5 h:.5,1.75,3.5','trap':'k:0,1.75,2.75 c:2 h:0,.5,1,1.5,2,2.5,3,3.25,3.5,3.75','rock':'k:0,.5,2,2.5 s:1,3 h:0,.5,1,1.5,2,2.5,3,3.5 o:3.5','waltz':'k:0 b:1,2 x:1.5,2.5','none':''}
M={'sync':[(0,.65),(.75,.35),(1.5,.65),(2.5,.4),(3.25,.6)],'finger':[(0,.8),(1.5,.45),(2,.7),(3.5,.4)],'space':[(.15,1.9),(2.6,1.1)],'answer':[(0,.4),(.5,.4),(1,.75),(2.5,.4),(3,.75)],'lyric':[(0,1.4),(1.5,.45),(2,1),(3,.8)],'arp':[(0,.45),(.5,.45),(1.5,.45),(2,.45),(2.5,.45),(3.5,.4)],'hook':[(0,.8),(1,.4),(1.5,.4),(2,.9),(3,.8)],'ost':[(x,.4) for x in np.arange(0,4,.5)],'stacc':[(0,.19),(.75,.22),(1.5,.22),(2,.19),(3.25,.23)],'riff':[(0,.65),(.75,.2),(1,.4),(2,.65),(2.75,.2),(3,.8)],'counter':[(0,1.2),(1.5,.75),(2.5,1.25)]}
CON=[(0,2,1,4,2,0,1,-1),(0,-1,2,1,3,2,-1,0),(2,4,3,1,0,2,1,-1),(0,3,2,4,5,3,1,2),(0,1,3,2,0,-2,-1,1),(1,0,-2,1,2,4,2,0),(0,4,1,3,2,5,3,1),(-1,1,0,2,3,1,4,2)]
def parse():
 a=[]
 for line in DATA.splitlines():
  if ';' not in line:cat,*labels=line.split('|');category=dict(zip(LANGS,labels));continue
  names,arr=line.split(';');ko,en,ja=names.split('/');bpm,meter,lead,acc,bass,groove,harm,form=arr.split();a.append((101+len(a),cat,category,dict(zip(LANGS,[ko,en,ja,en,en,en,en])),int(bpm),int(meter),lead,acc,bass,groove,harm,form))
 assert len(a)==100
 trans=[line.split('|') for line in Path(__file__).with_name('translations.txt').read_text(encoding='utf-8').splitlines()]
 assert len(trans)==100 and all(len(row)==4 for row in trans)
 for row,values in zip(a,trans):row[3].update(dict(zip(['zh-Hans','es','fr','de'],values)))
 return a

def render(job):
 p,out=job;n,cat,category,title,bpm,meter,lead,acc,bass,groove,harm,form=p;rng=np.random.default_rng(n*47389+617);u=60/bpm*(.5 if meter==6 else 1);bar=u*meter;bars=max(12,min(40,int(round(51/bar/4))*4));intro=2 if bars<20 else 4;duration=bars*bar+1.05
 mix=np.zeros((int(duration*SR),2),np.float32);scale,progs=HARM[harm];prog=progs[int(rng.integers(len(progs)))];root=int(rng.choice([48,50,51,53,55,57,58]));seven=harm in ('jazz','major','soul','dorian','blues');cache={};ds={k:drum(k,rng) for k in 'kshotcbxr'}
 def pitch(d):return root+scale[d%7]+12*(d//7)
 def add(kind,mid,start,d,vol,pan=0):
  if kind=='none':return
  start+=float(rng.uniform(-.008,.008));vol*=float(rng.uniform(.92,1.08))
  if kind in ds:a=ds[kind]
  else:
   d=max(.075,round(d/.025)*.025);key=(kind,mid,d)
   if key not in cache:cache[key]=tone(kind,mid,d,rng)
   a=cache[key]
  i=max(0,int(start*SR));j=min(len(mix),i+len(a))
  if j<=i:return
  a=a[:j-i]*vol;mix[i:j,0]+=a*math.sqrt((1-pan)*.5);mix[i:j,1]+=a*math.sqrt((1+pan)*.5)
 contour=CON[int(rng.integers(len(CON)))];contour=tuple(x+int(rng.choice([-1,0,0,1])) for x in contour);motif=[]
 for b in range(bars):
  ph='intro' if b<intro else 'outro' if b>=bars-intro else 'B' if bars*.43<=b<bars*.70 else 'A';ch=prog[(b-intro)%len(prog)];last=b==bars-1;start=b*bar;lift={'intro':.53,'A':.87,'B':1.02,'outro':.57}[ph]
  if ph=='B':ch=prog[(b-intro+1)%len(prog)] if b%3 else (3 if harm!='dark' else 1)
  if b>=bars-2:ch=4 if b==bars-2 and harm!='dark' else 0
  degrees=[ch,ch+2,ch+4]+([ch+6] if seven else [])
  if bass!='none':
   if bass=='cello' or groove=='none':bp=[(0,meter*.91,ch)]
   elif groove in ('swing','brush') and harm in ('jazz','blues'):bp=[(k,.74,ch+[0,2,4,6,4,2][k%6]) for k in range(meter)]
   elif groove in ('funk','disco','house','edm','dnb','break','trap','rock') and meter==4:bp=[(0,.7,ch),(1.5,.36,ch+4),(2,.65,ch+7),(3.25,.45,ch)]
   else:bp=[(0,.85,ch),(meter/2,.82,ch+4)]
   if last:bp=[(0,meter*.9,0)]
   for pos,d,deg in bp:
    mid=pitch(deg)-12
    while mid>47:mid-=12
    while mid<31:mid+=12
    add(bass,mid,start+pos*u,min(d,meter-pos)*u,.20*lift)
  notes=sorted([pitch(d)+12-(12 if pitch(d)+12>76 else 0) for d in degrees])
  if last or acc in ('strings','pad'):positions=[(0,meter*.95,notes)]
  elif form in ('finger','arp','ost','counter') or acc in ('guitar','harp','mandolin','pizz','pluck'):
   arp=list(range(6)) if meter==6 else list(np.arange(0,meter,.5)) if form=='ost' else [x for x in (0,.5,1.5,2,2.5,3.5,4.5) if x<meter];positions=[(x,.43 if form=='ost' else .72,[notes[(i+b%2)%len(notes)]]) for i,x in enumerate(arp)]
  elif groove in ('funk','disco','house','latin','break'):positions=[(x,.42,notes) for x in (.5,1.5,2.5,3.5,4.5) if x<meter]
  elif meter==3:positions=[(1,.78,notes),(2,.70,notes)]
  else:positions=[(0,1.55,notes),(2.5,.95,notes)]
  for pos,d,ns in positions:
   if pos>=meter:continue
   for k,mid in enumerate(ns):add(acc,mid,start+pos*u+k*(.012 if acc=='guitar' else .002),min(d,meter-pos)*u,.105*lift/(len(ns)**.42),-.42+k*.18)
  if ph=='B' and acc not in ('pad','strings') and groove not in ('none','swing','brush'):
   for d in degrees[:3]:add('pad',pitch(d)+12,start,meter*.95*u,.04,.45)
  if b>=intro-1 and (ph!='outro' or b%2==0 or last):
   rhythm=[(x*meter/4,d*meter/4) for x,d in M[form]]
   if ph=='B' and b%2:rhythm=[(x+.25,d*.85) for x,d in rhythm if x+.25<meter]
   if last:rhythm=[(0,meter*.84)]
   elif b%4==3:rhythm=rhythm[:-1] or rhythm
   base=7+(2 if ph=='B' else 0)+(1 if b%8 in (4,5) else 0)
   for k,(pos,d) in enumerate(rhythm):
    if form in ('arp','ost'):deg=degrees[(k+b%2)%len(degrees)]+7+(7 if k%5==4 and form=='arp' else 0)
    else:
     target=base+contour[(k+b%4*2)%len(contour)];poss=[x for x in range(5,16) if x%7 in {z%7 for z in degrees}];deg=min(poss,key=lambda x:abs(x-target)) if k==0 or d>=.8 else target
    if last:deg=7
    mid=pitch(deg)
    while mid<58:mid+=12
    while mid>82:mid-=12
    if lead in ('cello','dist'):mid-=12
    vol=.19*lift*(.85 if form in ('ost','stacc') else 1)*(.55 if b==intro-1 else 1);add(lead,mid,start+pos*u,min(d,meter-pos)*u,vol,.13);motif.append((b,round(pos,3),mid))
    if ph=='B' and k==0 and lead in ('strings','horn','saw','flute'):add(lead,mid-12,start+pos*u,min(d,meter-pos)*u,vol*.30,-.2)
  if groove!='none' and not last and (b>=intro-1 or groove in ('folk','house','rock')):
   for pat in G[groove].split():
    kind,ps=pat.split(':');ps=list(map(float,ps.split(',')))
    if meter==6:ps=[0,3] if kind in 'kt' else [3] if kind in 'scb' else [.5,1.5,2.5,3.5,4.5,5.5]
    for pos in ps:
     if pos>=meter or (ph=='outro' and kind in 'sco'):continue
     strength=.62 if groove in ('brush','soft','folk','waltz','minimal') else .95 if groove in ('edm','rock','dnb') else .8;v={'k':.32,'s':.23,'c':.21,'t':.23,'b':.10,'h':.082,'o':.09,'r':.075,'x':.095}[kind];add(kind,0,start+pos*u,.1,v*strength*lift*(.73 if pos%1 else 1),.32 if kind in 'hrxo' else 0)
   if b%8==7 and ph!='outro' and groove in ('epic','tom','rock','edm','dnb','break'):
    for pos in (meter-.75,meter-.5,meter-.25):add('t' if groove in ('epic','tom','rock') else 's',0,start+pos*u,.1,.13*lift)
 dry=mix.copy();wet=.11 if groove in ('none','tom','epic') else .065
 for delay,decay in ((.037,1),(.071,.62),(.113,.39),(.181,.23),(.293,.14)):
  d=int(SR*delay);mix[d:,0]+=dry[:-d,1]*wet*decay;mix[d:,1]+=dry[:-d,0]*wet*decay
 del dry;mix=sosfilt(butter(2,32,fs=SR,btype='highpass',output='sos'),mix,axis=0).astype(np.float32);mix[:1280]*=np.linspace(0,1,1280)[:,None];fade=int(.85*SR);mix[-fade:]*=np.linspace(1,0,fade)[:,None];rms=float(np.sqrt(np.mean(mix**2)));mix*=min(3,10**(-18/20)/max(rms,1e-8));mix=np.tanh(mix*1.04);mix*=min(1,.84/float(np.max(np.abs(mix))));pcm=(mix*32767).astype('<i2');sig=hashlib.sha256(pcm.tobytes()).hexdigest()
 slug=re.sub(r'[^a-z0-9]+','_',title['en'].lower()).strip('_');name=f'frame_bgm_{n}_{slug}.m4a';dest=out/name
 subprocess.run(['ffmpeg','-v','error','-nostdin','-y','-f','s16le','-ar',str(SR),'-ac','2','-i','pipe:0','-ar','44100','-c:a','aac','-b:a','128k','-threads','1','-movflags','+faststart','-metadata',f'title={title["en"]}',str(dest)],input=pcm.tobytes(),check=True)
 raw=dest.read_bytes();probe=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-show_format','-of','json',str(dest)]));st=probe['streams'][0];assert st['codec_name']=='aac' and st['sample_rate']=='44100' and st['channels']==2;dur=float(probe['format']['duration']);assert abs(dur-duration)<.15
 doc=dict(id=f'frame_original_bgm_v1_{n}',type='music',file='full_m4a/'+name,title=title,category_id=cat,category=category,bpm=bpm,duration_seconds=round(dur,3),meter=f'{meter}/{8 if meter==6 else 4}',key_midi_tonic=root,mode=harm,keywords=list(dict.fromkeys(list(title.values())+list(category.values())+[lead,acc,bass,groove,form,'instrumental','BGM'])),codec='AAC-LC',sample_rate_hz=44100,channels=2,bitrate_kbps_nominal=128,bytes=len(raw),sha256=hashlib.sha256(raw).hexdigest(),source='FRAME original procedural score; original synthesized timbres and percussion; no external samples or recordings',loop_seamless=False,vocals=False)
 qa=dict(id=doc['id'],duration=dur,bytes=len(raw),pcm_sha256=sig,score_sha256=hashlib.sha256(json.dumps(motif).encode()).hexdigest(),arrangement=list(p[4:]))
 return doc,qa

def main():
 root=Path(sys.argv[1]).resolve();full=root/'ios/VideoEditApp/BuiltInMusic';lite=root/'ios/VideoEditApp/ResourcesLite/BuiltInMusic';out=full/'full_m4a';out.mkdir(parents=True,exist_ok=True);(lite/'full_m4a').mkdir(parents=True,exist_ok=True);tracks=[];qa=[]
 with cf.ProcessPoolExecutor(max_workers=4) as ex:
  for t,q in ex.map(render,[(p,out) for p in parse()]):tracks.append(t);qa.append(q);print(t['id'],t['title']['en'],t['duration_seconds'],flush=True)
 assert len({t['sha256'] for t in tracks})==len({q['pcm_sha256'] for q in qa})==len({q['score_sha256'] for q in qa})==100
 assert len({tuple(q['arrangement']) for q in qa})==100
 doc=dict(schema_version=1,pack_id='frame_original_bgm_v1',format='AAC-LC / M4A',purpose='FRAME original instrumental music replacement',edition='original_studio_100',tracks=tracks)
 def write(path,data):path.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
 write(full/'catalog.json',doc);selected=[t for t in tracks if int(t['id'].split('_')[-1]) in [101,106,116,126,136]]
 for t in selected:shutil.copyfile(full/t['file'],lite/t['file'])
 write(lite/'catalog.json',{**doc,'tracks':selected});(root/'ios/FullMusicSelection.txt').write_text('# FRAME Full BGM — prefix # to exclude.\n'+'\n'.join(Path(t['file']).name for t in tracks)+'\n',encoding='utf-8');write(root/'qa_report.json',{'tracks':qa,'total_bytes':sum(t['bytes'] for t in tracks),'total_seconds':sum(t['duration_seconds'] for t in tracks),'limitations':'Distinct PCM and score hashes are not a perceptual listening review.'})
if __name__=='__main__':main()
