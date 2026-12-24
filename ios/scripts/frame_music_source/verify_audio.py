import concurrent.futures as cf, hashlib,json,subprocess,sys
from pathlib import Path
import numpy as np
from scipy.signal import stft
root=Path(sys.argv[1]);full=root/'ios/VideoEditApp/BuiltInMusic';doc=json.loads((full/'catalog.json').read_text());qa=json.loads((root/'qa_report.json').read_text())
def check(t):
 p=full/t['file'];raw=p.read_bytes();assert len(raw)==t['bytes'] and hashlib.sha256(raw).hexdigest()==t['sha256']
 data=subprocess.check_output(['ffmpeg','-v','error','-nostdin','-i',str(p),'-f','f32le','-ar','44100','-ac','2','pipe:1']);x=np.frombuffer(data,'<f4').reshape(-1,2);assert np.isfinite(x).all();peak=float(np.max(np.abs(x)));rms=float(np.sqrt(np.mean(x*x)));assert peak<1 and rms>.005
 frame=4410;block=x[:len(x)//frame*frame].reshape(-1,frame,2);quiet=(np.sqrt(np.mean(block*block,axis=(1,2)))<.001);assert quiet.mean()<.35
 # Compare coarse audio fingerprints: relative chroma transitions, onset envelope, spectral band shape.
 y=x.mean(axis=1)[::4];f,tm,z=stft(y,fs=11025,nperseg=2048,noverlap=1024);z=np.abs(z);valid=(f>60)&(f<5000);bins=(np.rint(69+12*np.log2(f[valid]/440)).astype(int)%12);ch=np.array([z[valid][bins==k].sum(axis=0) for k in range(12)]);ch/=np.maximum(ch.sum(axis=0),1e-9)
 # Sorted chroma mean is key invariant; rhythm autocorrelation and spectral relative energy are independent of title.
 band_edges=[0,100,250,500,1000,2000,4000,5500];bands=np.array([np.mean(np.sum(z[(f>=a)&(f<b)]**2,axis=0)) for a,b in zip(band_edges,band_edges[1:])]);bands=np.log10(bands/max(bands.sum(),1e-9)+1e-7)
 onset=np.maximum(0,np.diff(z,axis=1)).sum(axis=0);onset=onset-onset.mean();ac=np.correlate(onset,onset,'full')[len(onset)-1:];ac=ac[1:45]/max(ac[0],1e-10)
 fp=np.concatenate([np.sort(ch.mean(axis=1)),np.sort(ch.std(axis=1)),ac,bands]);return {'id':t['id'],'decoded_pcm_sha256':hashlib.sha256(data).hexdigest(),'peak_dbfs':round(20*np.log10(peak),2),'rms_dbfs':round(20*np.log10(rms),2),'quiet_fraction':round(float(quiet.mean()),4)},fp
with cf.ThreadPoolExecutor(max_workers=4) as ex: result=list(ex.map(check,doc['tracks']))
assert len({r[0]['decoded_pcm_sha256'] for r in result})==100
f=np.array([r[1] for r in result]);f=(f-f.mean(axis=0))/np.maximum(f.std(axis=0),.001);dist=np.sqrt(((f[:,None,:]-f[None,:,:])**2).mean(axis=2));np.fill_diagonal(dist,np.inf)
nearest=[]
for i,j in sorted(zip(*np.triu_indices(100,1)),key=lambda pair:dist[pair])[:10]:nearest.append({'a':doc['tracks'][i]['id'],'b':doc['tracks'][j]['id'],'feature_distance':round(float(dist[i,j]),4)})
qa['decode_checks']=[r[0] for r in result];qa['nearest_coarse_feature_pairs']=nearest;qa['limitations']='100 unique encoded/decoded audio and score hashes; no clipping or excessive silence. Coarse feature distance is diagnostic only; no validated perceptual threshold or human listening review.';(root/'qa_report.json').write_text(json.dumps(qa,ensure_ascii=False,indent=2)+'\n')
print('PASS',len(result), 'duration',qa['total_seconds'],'bytes',qa['total_bytes'],'peak range',min(r[0]['peak_dbfs'] for r in result),max(r[0]['peak_dbfs'] for r in result),'RMS range',min(r[0]['rms_dbfs'] for r in result),max(r[0]['rms_dbfs'] for r in result));print(nearest)
