#!/usr/bin/env python3
"""Import the locally generated FRAME Stable Audio HQ pack into a clean Git worktree."""
import argparse
import collections
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

LANGS = ('ko','en','ja','zh-Hans','es','fr','de')
CATEGORIES = {
 'Vlog': ('vlog','브이로그','Vlog','Vlog','日常记录','Videoblog','Vlog','Vlog'),
 'Calm': ('calm','감성·힐링','Calm','癒やし','舒缓治愈','Relajación','Détente','Entspannung'),
 'Happy': ('happy','밝은·신나는','Happy','明るい','欢快','Alegre','Joyeux','Fröhlich'),
 'Travel': ('travel','여행·풍경','Travel','旅行・風景','旅行风景','Viajes','Voyage','Reise'),
 'Cinematic': ('cinematic','시네마틱','Cinematic','シネマティック','电影感','Cinemático','Cinématique','Filmisch'),
 'Energy': ('energetic','운동·에너지','Energy','運動・エネルギー','运动活力','Energía','Énergie','Energie'),
 'Nostalgic': ('nostalgic','슬픔·추억','Nostalgic','思い出・切なさ','怀旧感伤','Nostalgia','Nostalgie','Nostalgie'),
 'Cute': ('cute','귀여운·코믹','Cute','かわいい・コミカル','可爱幽默','Tierno','Mignon','Niedlich'),
 'Mystery': ('mystery','긴장·미스터리','Mystery','ミステリー','悬疑','Misterio','Mystère','Mystery'),
 'Business': ('business','비즈니스·소개','Business','ビジネス・紹介','商务介绍','Negocios','Professionnel','Business'),
}
COUNTS = dict(zip(CATEGORIES, (20,15,15,10,10,10,5,5,5,5)))
LITE = (1,21,51,61,71)
PACK = 'frame_original_bgm_v1' # existing loader contract; new track IDs never overlap retired packs
EDITION = 'stable_audio_hq_100'
# Localized track titles ordered by source manifest ID: KO | JA | ZH | ES | FR | DE.
TITLES = '''아침 커피|朝のコーヒー|晨间咖啡|Café de la mañana|Café du matin|Morgenkaffee
작은 행복|小さな幸せ|小小幸福|Pequeña felicidad|Petit bonheur|Kleines Glück
일요일 시장|日曜の市場|周日集市|Mercado dominical|Marché du dimanche|Sonntagsmarkt
부엌 이야기|キッチンの物語|厨房故事|Historias de cocina|Histoires de cuisine|Küchengeschichten
일상의 산책|いつもの散歩|日常散步|Paseo cotidiano|Promenade quotidienne|Alltagsspaziergang
갓 세탁한 빨래|洗いたての洗濯物|清新衣物|Ropa recién lavada|Linge frais|Frische Wäsche
다시 집으로|おかえり|再次回家|De vuelta a casa|De retour chez soi|Wieder zu Hause
창가의 정원|窓辺の庭|窗边花园|Jardín en la ventana|Jardin à la fenêtre|Fenstergarten
작은 순간들|小さな瞬間|小小瞬间|Pequeños momentos|Petits moments|Kleine Momente
오후의 자전거|午後の自転車|午后骑行|Bicicleta de tarde|Vélo de l’après-midi|Nachmittagsradtour
동네 카페|街角のカフェ|街角咖啡馆|Café del barrio|Café du quartier|Nachbarschaftscafé
아침 식탁|朝食のテーブル|早餐餐桌|Mesa del desayuno|Table du petit-déjeuner|Frühstückstisch
너와 함께한 하루|君と過ごす一日|与你共度一天|Un día contigo|Une journée avec toi|Ein Tag mit dir
종이 노트|紙のノート|纸质笔记本|Cuaderno de papel|Carnet de papier|Notizbuch
주말의 볼일|週末の用事|周末杂事|Recados de fin de semana|Courses du week-end|Wochenendbesorgungen
황금빛 토스트|こんがりトースト|金黄吐司|Tostada dorada|Toast doré|Goldener Toast
베란다 바람|バルコニーの風|阳台微风|Brisa del balcón|Brise du balcon|Balkonbrise
소박한 기쁨|ささやかな喜び|简单快乐|Alegría sencilla|Joie simple|Einfache Freude
포근한 저녁|心地よい夕暮れ|温馨夜晚|Tarde acogedora|Soirée douillette|Gemütlicher Abend
새로운 일상|新しい日課|新的日常|Nueva rutina|Nouvelle routine|Neue Routine
느긋한 일요일|のんびり日曜日|悠闲周日|Domingo tranquilo|Dimanche tranquille|Ruhiger Sonntag
고요한 숲|静かな森|静谧森林|Bosque tranquilo|Forêt paisible|Stiller Wald
푸른 시간|ブルーアワー|蓝调时刻|Hora azul|Heure bleue|Blaue Stunde
잔잔한 물결|静かな水面|平静水面|Aguas tranquilas|Eau calme|Stilles Wasser
구름 바라보기|雲を眺めて|仰望云朵|Mirando las nubes|Observer les nuages|Wolken beobachten
부드러운 파도|穏やかな潮|柔和潮汐|Marea suave|Marée douce|Sanfte Gezeiten
겨울 담요|冬の毛布|冬日毛毯|Manta de invierno|Couverture d’hiver|Winterdecke
떠다니는 잎사귀|漂う葉|漂浮的叶子|Hojas flotantes|Feuilles flottantes|Treibende Blätter
늦은 밤의 차|夜更けのお茶|深夜茶香|Té nocturno|Thé de nuit|Tee zur späten Stunde
부드러운 비|やさしい雨|细雨|Lluvia suave|Pluie douce|Sanfter Regen
달빛 정원|月明かりの庭|月光花园|Jardín lunar|Jardin au clair de lune|Mondgarten
펼쳐진 책|開いた本|打开的书|Libro abierto|Livre ouvert|Offenes Buch
따뜻한 빛|温かな光|温暖光芒|Luz cálida|Lumière chaude|Warmes Licht
아침 안개|朝もや|晨雾|Niebla matinal|Brume matinale|Morgennebel
편안한 숨|ほっとひと息|轻松呼吸|Respira tranquilo|Respire doucement|Durchatmen
햇살 속 발걸음|陽だまりの足取り|阳光脚步|Pasos soleados|Pas ensoleillés|Sonnige Schritte
색깔의 행진|色彩のパレード|色彩游行|Desfile de colores|Défilé de couleurs|Farbenparade
좋은 소식|うれしい知らせ|好消息|Buenas noticias|Bonne nouvelle|Gute Nachrichten
여름 레모네이드|夏のレモネード|夏日柠檬水|Limonada de verano|Limonade d’été|Sommerlimonade
주머니 속 햇살|ポケットの太陽|口袋里的阳光|Sol de bolsillo|Soleil de poche|Sonne in der Tasche
주말아 안녕|週末、こんにちは|周末你好|Hola, fin de semana|Bonjour, week-end|Hallo Wochenende
반짝이는 아이디어|ひらめき|闪亮创意|Ideas brillantes|Idées lumineuses|Glänzende Ideen
즐거운 우회길|楽しい寄り道|快乐绕路|Desvío feliz|Détour joyeux|Fröhlicher Umweg
춤추는 신발|ダンスシューズ|舞鞋|Zapatos de baile|Chaussures de danse|Tanzschuhe
새 출발|新たなスタート|全新开始|Nuevo comienzo|Nouveau départ|Neuanfang
작은 승리|小さな勝利|小小胜利|Pequeña victoria|Petite victoire|Kleiner Sieg
소풍 시간|ピクニックの時間|野餐时光|Hora de picnic|Heure du pique-nique|Picknickzeit
톡톡 버블|はじける泡|泡泡轻响|Burbujas|Bulles pétillantes|Sprudelnde Blasen
세상아 좋은 아침|世界よ、おはよう|世界早安|Buenos días, mundo|Bonjour le monde|Guten Morgen, Welt
주말의 미소|週末の笑顔|周末微笑|Sonrisa de fin de semana|Sourire du week-end|Wochenendlächeln
새로운 곳으로|新しい場所へ|前往新地方|Un lugar nuevo|Quelque part ailleurs|Irgendwo neu
바닷바람|海風|海风|Brisa marina|Brise marine|Meeresbrise
산길|山道|山间道路|Camino de montaña|Route de montagne|Bergstraße
도시의 기차|街の電車|城市列车|Tren urbano|Train urbain|Stadtbahn
사막의 일출|砂漠の日の出|沙漠日出|Amanecer en el desierto|Lever de soleil au désert|Wüstensonnenaufgang
섬과 섬 사이|島めぐり|跳岛之旅|De isla en isla|D’île en île|Inselhüpfen
북쪽 하늘|北の空|北方天空|Cielos del norte|Ciels du Nord|Nordhimmel
길가의 모텔|街道沿いのモーテル|路边汽车旅馆|Motel de carretera|Motel au bord de la route|Straßenmotel
다리를 건너|橋を渡って|穿过桥梁|Al cruzar el puente|De l’autre côté du pont|Über die Brücke
항구의 노을|港の夕焼け|港湾落日|Atardecer en el puerto|Coucher de soleil au port|Hafensonnenuntergang
아름다운 추억|美しい思い出|美好回忆|Bellos recuerdos|Beaux souvenirs|Schöne Erinnerungen
새로운 장|新たな章|新的篇章|Un nuevo capítulo|Un nouveau chapitre|Ein neues Kapitel
첫 빛|最初の光|初光|Primera luz|Première lumière|Erstes Licht
언덕 너머|丘の向こう|山丘之外|Más allá de las colinas|Au-delà des collines|Hinter den Hügeln
긴 여정|長い旅|漫长旅程|El largo viaje|Le long voyage|Die lange Reise
고요한 영웅|静かな英雄|沉默英雄|Héroe silencioso|Héros discret|Stiller Held
전환점|転機|转折点|Punto de inflexión|Tournant|Wendepunkt
스카이라인|スカイライン|天际线|Horizonte urbano|Silhouette urbaine|Skyline
내일에게 보내는 편지|明日への手紙|写给明天的信|Cartas al mañana|Lettres à demain|Briefe an morgen
열린 지평선|開けた地平線|开阔地平线|Horizontes abiertos|Horizons ouverts|Offene Horizonte
계속 나아가|進み続けよう|继续前进|Sigue adelante|Continue d’avancer|Immer weiter
빠른 차선|追い越し車線|快车道|Carril rápido|Voie rapide|Überholspur
파워 서킷|パワーサーキット|能量回路|Circuito de potencia|Circuit de puissance|Power-Zirkel
더 멀리|もっと遠くへ|走得更远|Ve más lejos|Va plus loin|Geh weiter
최고의 컨디션|最高のコンディション|巅峰状态|Forma óptima|Au sommet de sa forme|Topform
추진력|勢い|动能|Impulso|Élan|Schwung
거리 질주|街を駆ける|街头冲刺|Carrera urbana|Sprint urbain|Straßensprint
일어나 달려|立ち上がって走ろう|起身奔跑|Levántate y corre|Lève-toi et cours|Aufstehen und laufen
완전한 집중|全力集中|全神贯注|Concentración total|Concentration totale|Volle Konzentration
승리의 한 바퀴|勝利の一周|胜利绕场|Vuelta de honor|Tour d’honneur|Ehrenrunde
비 내리는 창가|雨の窓辺|雨中窗边|Ventana lluviosa|Fenêtre sous la pluie|Regnerisches Fenster
오래된 사진들|古い写真|旧照片|Fotos antiguas|Vieilles photos|Alte Fotos
마지막 편지|最後の手紙|最后一封信|Última carta|Dernière lettre|Letzter Brief
저물어가는 여름|過ぎゆく夏|渐逝夏日|Verano que se desvanece|Été qui s’efface|Verblassender Sommer
먼 추억|遠い思い出|遥远回忆|Recuerdos lejanos|Souvenirs lointains|Ferne Erinnerungen
작은 모험|小さな冒険|小小冒险|Pequeñas aventuras|Petites aventures|Kleine Abenteuer
졸린 강아지|眠そうな子犬|困倦小狗|Cachorro dormilón|Chiot somnolent|Müder Welpe
호기심 많은 고양이|好奇心いっぱいの猫|好奇小猫|Gato curioso|Chat curieux|Neugierige Katze
재미있는 발걸음|おかしな足取り|有趣小步|Pasitos graciosos|Petits pas amusants|Lustige kleine Schritte
복숭아 소풍|桃のピクニック|桃子野餐|Picnic de melocotón|Pique-nique aux pêches|Pfirsichpicknick
숨겨진 단서|隠された手がかり|隐藏线索|Pistas ocultas|Indices cachés|Verborgene Hinweise
한밤의 신호|真夜中の信号|午夜信号|Señal de medianoche|Signal de minuit|Mitternachtssignal
문 뒤에서|扉の向こう|门后|Detrás de la puerta|Derrière la porte|Hinter der Tür
답 없는 질문|答えのない問い|未解之问|Sin respuesta|Sans réponse|Unbeantwortet
조용한 추격|静かな追跡|无声追逐|Persecución silenciosa|Poursuite silencieuse|Stille Verfolgung
새로운 아이디어|新しいアイデア|新创意|Nuevas ideas|Nouvelles idées|Neue Ideen
깔끔한 선|すっきりしたライン|简洁线条|Líneas limpias|Lignes épurées|Klare Linien
간결하게|シンプルに|化繁为简|Hazlo sencillo|Fais simple|Mach es einfach
함께 앞으로|共に前へ|携手前行|Adelante juntos|En avant ensemble|Gemeinsam vorwärts
도시의 불빛|街の灯り|城市灯火|Luces de la ciudad|Lumières de la ville|Lichter der Stadt'''.splitlines()


def run(*args, **kw):
    return subprocess.run(args, check=True, **kw)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def dump(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def replacement(text, old, new):
    require(text.count(old) == 1, 'Source contract differs; stop without applying: ' + old[:150])
    return text.replace(old, new, 1)


def probe(path):
    result = run('ffprobe','-v','error','-select_streams','a:0','-show_entries',
                 'stream=codec_name,profile,sample_rate,channels,duration:format=duration',
                 '-of','json',str(path),capture_output=True,text=True)
    data = json.loads(result.stdout)
    stream = data['streams'][0]
    stream['seconds'] = float(stream.get('duration') or data['format']['duration'])
    return stream


def patch_tests(root):
    p = root/'ios/scripts/verify_build_resources.py'
    t = p.read_text()
    t = replacement(t, 'require(len(full_tracks) == 100 and len(counts) == 20 and set(counts.values()) == {5},\n            "Full 음악은 20개 카테고리 각 5곡")',
      'require(len(full_tracks) == 100 and dict(counts) == '+repr({CATEGORIES[k][0]:v for k,v in COUNTS.items()})+',\n            "Full Stable Audio HQ 100곡 카테고리 불일치")')
    t = replacement(t, '{"original_100", "original_studio_100"}', '{"stable_audio_hq_100"}')
    t = replacement(t, 'range(101, 201) if edition == "original_studio_100" else range(1, 101)', 'range(201, 301)')
    t = replacement(t, '("101", "106", "116", "126", "136") if edition == "original_studio_100" else ("01", "05", "07", "11", "15")', repr(tuple(str(200+n) for n in LITE)))
    q = root/'ios/scripts/test_package_full_music.py'
    u = replacement(q.read_text(), '(101, 106, 116, 126, 136) if ORIGINAL.get("edition") == "original_studio_100" else (1, 5, 7, 11, 15)', repr(tuple(200+n for n in LITE)))
    s = root/'ios/VideoEditAppTests/ProjectModelTests.swift'
    v = s.read_text()
    v = replacement(v, '["01", "05", "07", "11", "15"].map { "frame_original_bgm_v1_" + $0 }', '["201", "221", "251", "261", "271"].map { "frame_original_bgm_v1_" + $0 }')
    # Exact first-track ID and unique multilingual search instead of the retired track's title.
    require(v.count('frame_original_bgm_v1_01') == 4, 'Unexpected Swift test ID references')
    v = v.replace('frame_original_bgm_v1_01','frame_original_bgm_v1_201')
    v = replacement(v,'search: "아침 Morning 朝"','search: "아침 Coffee 朝"')
    for old,new in [('아침의 작은 행복','아침 커피'),('朝の小さな幸せ','朝のコーヒー'),('Morning Little Things','Morning Coffee'),('清晨的小幸福','晨间咖啡'),('Les petits bonheurs du matin','Café du matin'),('清晨 matin Morgen','晨间 matin Morgen')]:
        v = replacement(v,old,new)
    return {p:t,q:u,s:v}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo',type=Path,required=True)
    parser.add_argument('--source',type=Path,required=True)
    parser.add_argument('--bitrate',type=int,choices=(128,160,192),default=128)
    args=parser.parse_args()
    root=args.repo.resolve(); src=args.source.resolve()
    require(run('git','-C',str(root),'rev-parse','--show-toplevel',capture_output=True,text=True).stdout.strip()==str(root),'Use the repository root')
    require(not run('git','-C',str(root),'status','--porcelain',capture_output=True,text=True).stdout.strip(),'Use a clean dedicated Git worktree')
    for binary in ('ffmpeg','ffprobe'):
        require(shutil.which(binary),f'Install {binary}: brew install ffmpeg')
    full=root/'ios/VideoEditApp/BuiltInMusic'; lite=root/'ios/VideoEditApp/ResourcesLite/BuiltInMusic'
    require(src.is_dir() and root not in src.parents and src not in root.parents,'Source must be outside the repository')
    for folder in (full,lite):
        require(folder.is_dir() and not folder.is_symlink(),f'Unexpected folder: {folder}')
        old=json.loads((folder/'catalog.json').read_text())
        require(old.get('pack_id')==PACK and old.get('edition')=='original_studio_100','Unexpected existing music edition; stop')
    patches=patch_tests(root)
    manifest=json.loads((src/'music_catalog.json').read_text())
    require(isinstance(manifest,list) and len(manifest)==len(TITLES)==100,'Expected manifest and title count of 100')
    require([row['id'] for row in manifest]==list(range(1,101)),'Unexpected source IDs')
    require(collections.Counter(row['category'] for row in manifest)==COUNTS,'Unexpected source categories')
    require(len({row['filename'] for row in manifest})==100,'Duplicate source filenames')
    expected={row['filename'] for row in manifest}
    require({p.name for p in src.glob('*.wav')}==expected,'WAV files differ from manifest; remove extras separately, not automatically')
    for row in manifest:
        name=row['filename']; n=row['id']
        slug=re.sub(r'[^a-z0-9]+','_',row['title'].lower()).strip('_')
        require(name==f'{n:03d}_{slug}.wav' and re.fullmatch(r'[0-9]{3}_[a-z0-9_]+\.wav',name),'Unexpected source filename: '+name)
        require(row['model']=='medium' and row['decoder']=='same-l' and row['dit_dtype']=='fp32' and row['steps']==16 and row['cfg']==1.0 and row['seconds']==90,'Unexpected HQ metadata: '+name)
        require(float(row['bpm'])>0 and math.isfinite(float(row['bpm'])),'Invalid BPM')
    # Temporary files are outside the worktree; no old asset is removed until every new asset validates.
    with tempfile.TemporaryDirectory(prefix='frame-bgm-import-') as tmp:
        stage=Path(tmp); out=stage/'full'; light=stage/'lite'
        for folder in (out,light): (folder/'full_m4a').mkdir(parents=True)
        tracks=[]; source_hashes=set(); encoded_hashes=set(); provenance=[]
        for row,line in zip(manifest,TITLES):
            n=row['id']; name=row['filename']; wav=src/name
            require(wav.is_file() and not wav.is_symlink(),f'Invalid input: {name}')
            before=probe(wav)
            require(before['channels']==2 and abs(before['seconds']-90)<0.3,f'Unexpected WAV format/duration: {name}')
            sha=digest(wav); require(sha not in source_hashes,f'Duplicate WAV bytes: {name}'); source_hashes.add(sha)
            dest=out/'full_m4a'/f'frame_bgm_{200+n}_{Path(name).stem[4:]}.m4a'
            print(f'[{n:03d}/100] {name} -> {dest.name}',flush=True)
            run('ffmpeg','-nostdin','-v','error','-xerror','-n','-i',str(wav),'-map','0:a:0','-map_metadata','-1','-vn','-c:a','aac','-profile:a','aac_low','-b:a',f'{args.bitrate}k','-ar','44100','-ac','2','-movflags','+faststart',str(dest))
            after=probe(dest)
            require(after['codec_name']=='aac' and after.get('profile')=='LC' and int(after['sample_rate'])==44100 and after['channels']==2 and abs(after['seconds']-before['seconds'])<0.2,f'Invalid encoded audio: {dest.name}')
            run('ffmpeg','-nostdin','-v','error','-xerror','-i',str(dest),'-map','0:a:0','-f','null','-')
            encoded=digest(dest); require(encoded not in encoded_hashes,'Duplicate encoded audio: '+dest.name); encoded_hashes.add(encoded)
            ko,ja,zh,es,fr,de=line.split('|')
            title=dict(zip(LANGS,(ko,row['title'],ja,zh,es,fr,de)))
            category_id,*labels=CATEGORIES[row['category']]; cat=dict(zip(LANGS,labels))
            tracks.append(dict(id=f'{PACK}_{200+n}',type='music',file=f'full_m4a/{dest.name}',title=title,category_id=category_id,category=cat,bpm=row['bpm'],duration_seconds=round(after['seconds'],4),keywords=list(dict.fromkeys(list(title.values())+list(cat.values())+['instrumental','BGM',row['category']])),codec='AAC-LC',sample_rate_hz=44100,channels=2,bitrate_kbps_nominal=args.bitrate,bytes=dest.stat().st_size,sha256=encoded,source='User-generated Stable Audio 3 Medium / SAME-L, FP32, 16 steps; source manifest records generation settings',loop_seamless=False,vocals=False))
            provenance.append({**row,'wav_sha256':sha,'encoded_file':tracks[-1]['file'],'encoded_sha256':encoded,'vocals_requested':False,'bpm_is_prompt_target':True})
        doc=dict(schema_version=1,pack_id=PACK,format='AAC-LC / M4A',purpose='FRAME Stable Audio HQ instrumental BGM replacement',edition=EDITION,tracks=tracks)
        dump(out/'catalog.json',doc); dump(light/'catalog.json',{**doc,'tracks':[tracks[n-1] for n in LITE]})
        for n in LITE: shutil.copyfile(out/tracks[n-1]['file'],light/tracks[n-1]['file'])
        dump(stage/'BGM_GENERATION_MANIFEST.json',provenance)
        selection='\n'.join(['# FRAME Full BGM — prefix # to exclude.']+[Path(t['file']).name for t in tracks])+'\n'
        total=sum(t['bytes'] for t in tracks)
        doc_text=f'''# FRAME BGM — Stable Audio HQ 100곡 (2026-12-30)\n\n- iOS/iPadOS/Mac Catalyst Full 및 Android: 동일 신규 100곡. Apple Lite: 201, 221, 251, 261, 271번 5곡. 기존 효과음 유지.\n- 기존 신규 탐색용 음원 제거. 새 ID 201–300 및 새 파일명 사용; 기존 프로젝트의 독립 미디어 복사본과 Git 이력은 변경하지 않음.\n- Stable Audio 3 Medium, SAME-L, FP32, 16 steps, CFG 1.0, 90초 요청. 원본 WAV는 사용자 폴더에 보존.\n- AAC-LC 44.1kHz stereo {args.bitrate}kbps 목표, 7개 언어 제목/카테고리. BPM은 프롬프트 목표값이며 실측하지 않음. 보컬 없음은 생성 요청이며 전곡 청취로 확인 필요. 루프 경계 미보장.\n- Full {total/1024**2:.2f} MiB. 파일별 디코딩, 길이, 코덱, 채널, 바이트 및 SHA-256 검사; 동일 바이트 중복 검사. 청감 유사도, 음량 균일성 및 음악 품질은 별도 확인 필요.\n- 생성 프롬프트·seed·설정·원본/인코딩 해시: `BGM_GENERATION_MANIFEST.json`. 사용자 제공 manifest 기준; 생성 이력의 독립 검증은 하지 않음.\n- Stability AI 상업적 이용 및 앱 내 재배포 조건/등록 여부 확인 후 출시: https://stability.ai/license . 라이선스 확인을 완료한 것으로 간주하지 않음.\n- Apple/Android 실제 SDK 빌드, 기기 재생·추가·저장/재실행·내보내기·기존 프로젝트·즐겨찾기 및 앱 배포 용량 검증 미완료.\n'''
        # Avoid altering any unrelated assets, and leave the old pack recoverable in Git.
        for folder, staged in ((full,out),(lite,light)):
            shutil.rmtree(folder); shutil.copytree(staged,folder)
        (root/'ios/FullMusicSelection.txt').write_text(selection,encoding='utf-8')
        (root/'ios/BGM_LIBRARY.md').write_text(doc_text,encoding='utf-8')
        shutil.copyfile(stage/'BGM_GENERATION_MANIFEST.json',root/'ios/BGM_GENERATION_MANIFEST.json')
        for path,value in patches.items(): path.write_text(value,encoding='utf-8')
        for rel in ('FRAME_SPEC.md','CHANGELOG.md','QA_TEST_CASES.md','TEST_REPORT.md','android/IOS_PARITY_CHECKLIST.md'):
            p=root/rel
            if p.is_file():
                original=p.read_text(encoding='utf-8')
                note='\n\n## 2026-12-30 — Stable Audio HQ BGM 교체\n\n- Full/Android 100곡, Apple Lite 5곡, 새 ID 201–300, 기존 효과음·프로젝트 복사본 유지. 상세 `ios/BGM_LIBRARY.md`.\n- 로컬 변환/디코딩·길이·해시 검증 수행. 정적 회귀 게이트는 별도 실행. SDK/실기기 청취·추가·재실행·내보내기·배포 용량 및 상업 라이선스 확인은 미완료.\n'
                p.write_text(original.rstrip()+note,encoding='utf-8')
        print(f'Imported {len(tracks)} tracks; Full {total/1024**2:.2f} MiB. Run repository regression tests before committing.')

if __name__=='__main__':
    try: main()
    except (ValueError,OSError,KeyError,subprocess.CalledProcessError) as exc:
        raise SystemExit(f'Import stopped: {exc}')
