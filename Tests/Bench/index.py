import random, sqlite3, json, pathlib
random.seed(1234)
import sys
base=pathlib.Path(sys.argv[1]);base.mkdir(parents=True,exist_ok=False)
roots=['/Volumes/BenchmarkMusic']
(base/'sources.json').write_text(json.dumps(dict(roots=roots,hidden=[])))
db=sqlite3.connect(base/'tracks.sqlite')
db.execute('CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, stamp TEXT, rows BLOB NOT NULL)')
songs=["晨曦","雨夜","湖边","深秋","夜莺","晚钟","长街","重逢","青山","归帆"]
albums=["远岸","晚风","旧事","夜色","晨雾","孤城","星空","长歌","森林","公路"]
for k in range(5000):
  artist=f"艺人 {k%771+1:03d}"
  album=f"{random.choice(albums)} {k+1:04d}"
  folder=roots[0]+'/'+artist+'/'+album
  year=random.randrange(1960,2027)
  rate=random.choice([44100,48000,96000,192000])
  for t in range(10):
    title=f"{random.choice(songs)} {t+1:02d}"
    path=folder+"/"+title+".flac"
    row=dict(path=path,title=title,artist=artist,album=album,format='FLAC',rate=rate,bits=16 if rate==44100 else 24,duration=random.randrange(90,440),start=0,number=t+1,added=1797049400-k,id=path,albumID=folder+chr(31)+album,albumArtist=artist,disc=1,year=year)
    value=json.dumps([row],ensure_ascii=False,separators=(',',':')).encode()
    db.execute("INSERT OR REPLACE INTO files VALUES(?,?,?)",(path,"sample",value))
db.commit()
print(db.execute("select count(*),sum(path like '%远岸%') from files").fetchone())
db.close()
