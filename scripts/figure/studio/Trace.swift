import Foundation
import Metal
import simd

// Calcolo delle superfici visibili (Metal, solo in fase di produzione): per ogni punto profondità, gruppo, veste, muscolo.

let kernelSrc = """
#include <metal_stdlib>
using namespace metal;
struct Prim { float4 a,b,c0,c1,c2; int kind, group; float k; int label; };
struct Paint { float4 c0,c1,c2,o; uint mask; int muscle, p0, p1; };
struct Cloth { float4 plane, plane2; uint mask; int id, p0, p1; };
struct Joint { float4 p; float k, r0, r1, pad; };
struct U { float4 org, dx, dy, dir; int w,h,np,nPaint,nCloth,body; float far; float pad; float4 sole[2]; };
struct GB { float4 s; int lo, hi, p0, p1; };
struct Out { float depth; int group; int face; int tag; float nx, ny, nz; int part; };
static float smin(float a, float b, float k){ if(k<0.01) return min(a,b); float h=max(k-abs(a-b),0.0)/k; return min(a,b)-h*h*k*0.25; }
static float cone(float3 p, float3 a, float r1, float3 b, float r2){
  float3 ba=b-a; float l2=dot(ba,ba); float rr=r1-r2; float a2=l2-rr*rr; float il2=1.0/l2;
  float3 pa=p-a; float y=dot(pa,ba); float z=y-l2; float3 q=pa*l2-ba*y; float x2=dot(q,q); float y2=y*y*l2; float z2=z*z*l2;
  float k=sign(rr)*rr*rr*x2;
  if(sign(z)*a2*z2>k) return sqrt(x2+z2)*il2-r2;
  if(sign(y)*a2*y2<k) return sqrt(x2+y2)*il2-r1;
  return (sqrt(x2*a2*il2)+y*rr)*il2-r1; }
static float prim(constant Prim& q, float3 p){
  if(q.kind==0) return cone(p,q.a.xyz,q.a.w,q.b.xyz,q.b.w);
  if(q.kind==2){ float3 ba=q.b.xyz-q.a.xyz; float L=length(ba); float3 u=ba/L; float3 pa=p-q.a.xyz; float y=dot(pa,u)-L*0.5; float x=length(pa-u*dot(pa,u));
    float2 d=float2(x-q.a.w+q.b.w, abs(y)-L*0.5+q.b.w); return min(max(d.x,d.y),0.0)+length(max(d,0.0))-q.b.w; }
  float3 v=p-q.a.xyz; float3 l=float3(dot(v,q.c0.xyz),dot(v,q.c1.xyz),dot(v,q.c2.xyz));
  if(q.kind==1){ float k0=length(l/q.b.xyz); float k1=length(l/(q.b.xyz*q.b.xyz)); return k0*(k0-1.0)/max(k1,1e-5); }
  if(q.kind==3){ float3 d=abs(l)-q.b.xyz+q.a.w; return length(max(d,0.0))+min(max(d.x,max(d.y,d.z)),0.0)-q.a.w; }
  float2 t=float2(length(l.xz)-q.a.w,l.y); return length(t)-q.b.x; }
static float jk(constant Joint* J, int i, float3 p){ return J[i].k*(1.0-smoothstep(J[i].r0,J[i].r1,length(p-J[i].p.xyz))); }
static float scene(float3 p, constant U& u, constant Prim* P, constant Joint* J, constant GB* B, thread int& who, thread int& pi){
  float g[12]; for(int i=0;i<12;i++) g[i]=1e4; float best=1e4; int bl=-1, bp=-1;
  // un gruppo lontano più di ogni raccordo non cambia la superficie: basta la distanza dalla sua sfera
  if(u.body) for(int gr=0;gr<12;gr++){ if(B[gr].hi<=B[gr].lo) continue; float far=length(p-B[gr].s.xyz)-B[gr].s.w; if(far>9.0){ g[gr]=far; continue; }
    for(int i=B[gr].lo;i<B[gr].hi;i++) g[gr]=smin(g[gr],prim(P[i],p),g[gr]>9e3?0.0:P[i].k); }
  for(int i=B[11].hi;i<u.np;i++){ float d=prim(P[i],p); if(d<best){best=d;bl=12+P[i].label;bp=i;} }
  float body=1e4; who=bl; pi=bp;
  if(u.body){
    g[10]=max(g[10],-dot(u.sole[0],float4(p,1))); g[11]=max(g[11],-dot(u.sole[1],float4(p,1)));
    float m=1e4; int mi=0; for(int i=0;i<12;i++) if(g[i]<m){m=g[i];mi=i;}
    // giunture: 0 collo; per lato braccio: spalla, gomito; per lato gamba: anca, ginocchio, caviglia
    float aL=smin(g[2],g[4],jk(J,2,p)), aR=smin(g[3],g[5],jk(J,4,p));
    float lL=smin(smin(g[6],g[8],jk(J,6,p)),g[10],jk(J,7,p)), lR=smin(smin(g[7],g[9],jk(J,9,p)),g[11],jk(J,10,p));
    float t=smin(g[0],g[1],jk(J,0,p));
    body=smin(t,aL,jk(J,1,p)); body=smin(body,aR,jk(J,3,p)); body=smin(body,lL,jk(J,5,p)); body=smin(body,lR,jk(J,8,p));
    if(body<best){ best=body; who=mi; pi=-1; } }
  return best; }
kernel void trace(texture2d<float,access::write> dummy [[texture(0)]], constant U& u [[buffer(0)]], constant Prim* P [[buffer(1)]], constant Joint* J [[buffer(2)]],
  constant Paint* A [[buffer(3)]], constant Cloth* C [[buffer(4)]], device Out* o [[buffer(5)]], constant GB* B [[buffer(6)]], uint2 id [[thread_position_in_grid]]){
  if((int)id.x>=u.w||(int)id.y>=u.h) return;
  float3 ro=u.org.xyz+u.dx.xyz*(float(id.x)+0.5)+u.dy.xyz*(float(id.y)+0.5), rd=u.dir.xyz; float t=0; int who=-1,pi=-1; bool hit=false;
  for(int i=0;i<220;i++){ float d=scene(ro+rd*t,u,P,J,B,who,pi); if(d<0.02){hit=true;break;} t+=max(d*0.85,0.015); if(t>u.far) break; }
  device Out& r=o[id.y*u.w+id.x];
  if(!hit){ r.depth=1e5; r.group=-1; r.face=0; r.tag=0; r.nx=r.ny=r.nz=0; r.part=0; return; }
  float3 p=ro+rd*t; r.depth=t; r.group=who; r.face=0; r.tag=0;
  { int a1,a2; const float e=0.06; float2 h=float2(1,-1); float3 n=normalize(h.xyy*scene(p+h.xyy*e,u,P,J,B,a1,a2)+h.yyx*scene(p+h.yyx*e,u,P,J,B,a1,a2)+h.yxy*scene(p+h.yxy*e,u,P,J,B,a1,a2)+h.xxx*scene(p+h.xxx*e,u,P,J,B,a1,a2));
    r.nx=dot(n,normalize(u.dx.xyz)); r.ny=-dot(n,normalize(u.dy.xyz)); r.nz=-dot(n,rd); r.part=0; }
  if(who>=12){ constant Prim& q=P[pi]; 
    if(q.kind==2){ float3 ba=q.b.xyz-q.a.xyz; float L=length(ba); float3 un=ba/L; float y=dot(p-q.a.xyz,un); float x=length(p-q.a.xyz-un*y); float ex=q.a.w-x; float ey=min(y,L-y); r.face=ey<ex?(y<L*0.5?1:2):3; }
    if(q.kind==3){ float3 v=p-q.a.xyz; float3 l=float3(dot(v,q.c0.xyz),dot(v,q.c1.xyz),dot(v,q.c2.xyz)); float3 e=q.b.xyz-abs(l); int ax=e.x<e.y?(e.x<e.z?0:2):(e.y<e.z?1:2); r.face=1+ax*2+(l[ax]>0?1:0); }
    r.face+=pi*8; return; }
  float bd=1.0; int mu=0; for(int i=0;i<u.nPaint;i++){ if(!((A[i].mask>>who)&1u)) continue; float3 v=p-A[i].o.xyz; float q=length(float3(dot(v,A[i].c0.xyz),dot(v,A[i].c1.xyz),dot(v,A[i].c2.xyz))); if(q<bd){bd=q;mu=A[i].muscle;} }
  // corpo scolpito: il ventre che tiene la superficie dà la parte e il muscolo
  if(u.nPaint==0){ float m=1e4,m2=1e4; int near=0; for(int i=0;i<u.np;i++) if(P[i].group<12){ float d=prim(P[i],p); if(d<m){m=d; r.part=P[i].label;} if(P[i].label%32>0&&d<m2){m2=d; near=P[i].label;} } if(r.part==0&&who!=1&&m2-m<1.8) r.part=near; mu=r.part%32; r.part/=32; }
  int cl=0; for(int i=0;i<u.nCloth;i++){ if(((C[i].mask>>who)&1u)&&dot(C[i].plane,float4(p,1))<0&&dot(C[i].plane2,float4(p,1))<0){cl=C[i].id;break;} }
  if(who>=10&&cl==0) cl=9;
  r.tag=mu; r.face=cl; }
"""

struct UniformsT {
    var org = SIMD4<Float>(), dx = SIMD4<Float>(), dy = SIMD4<Float>(), dir = SIMD4<Float>()
    var w: Int32 = 0, h: Int32 = 0, np: Int32 = 0, nPaint: Int32 = 0, nCloth: Int32 = 0, body: Int32 = 1
    var far: Float = 0, pad: Float = 0
    var sole0 = SIMD4<Float>(), sole1 = SIMD4<Float>()
}
struct GroupBound { var s = SIMD4<Float>(); var lo: Int32 = 0, hi: Int32 = 0, p0: Int32 = 0, p1: Int32 = 0 }
struct Hit { var depth: Float; var group: Int32; var face: Int32; var tag: Int32; var nx: Float, ny: Float, nz: Float; var part: Int32 }

/// Macchina da presa ortogonale: azimut 0 = di fronte, 90 = dal suo lato sinistro (guarda a destra dell'immagine).
struct Cam {
    var az: Float, el: Float
    var dir: V3 { let f = V3(sin(rad(az)) * cos(rad(el)), sin(rad(el)), cos(rad(az)) * cos(rad(el))); return -f }
    var right: V3 { normalize(cross(dir, V3(0, 1, 0))) }
    var up: V3 { cross(right, dir) }
    func proj(_ p: V3) -> SIMD2<Float> { SIMD2(dot(p, right), -dot(p, up)) }
}
struct Box2 { var x0: Float = 1e9, y0: Float = 1e9, x1: Float = -1e9, y1: Float = -1e9
    mutating func add(_ p: SIMD2<Float>, _ r: Float) { x0 = min(x0, p.x - r); y0 = min(y0, p.y - r); x1 = max(x1, p.x + r); y1 = max(y1, p.y + r) }
    var w: Float { x1 - x0 }
    var h: Float { y1 - y0 } }

final class Tracer {
    let dev = MTLCreateSystemDefaultDevice()!, q: MTLCommandQueue, pso: MTLComputePipelineState
    init() { q = dev.makeCommandQueue()!; let lib = try! dev.makeLibrary(source: kernelSrc, options: nil); pso = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "trace")!) }
    func run(_ b: Build, _ props: Props, cam: Cam, box: Box2, w: Int, h: Int, body: Bool = true) -> [Hit] {
        var pr: [Prim] = [], gb: [GroupBound] = []
        for g in Int32(0)..<12 {
            let list = b.prims.filter { $0.group == g }; var e: [(V3, Float)] = []
            for q in list {
                let a = V3(q.a.x, q.a.y, q.a.z)
                if q.kind == 0 { e.append((a, q.a.w)); e.append((V3(q.b.x, q.b.y, q.b.z), q.b.w)) }
                else { e.append((a, q.kind == 1 ? max(q.b.x, max(q.b.y, q.b.z)) : q.a.w + q.b.x)) }
            }
            let c = e.isEmpty ? V3() : e.reduce(V3()) { $0 + $1.0 } / Float(e.count)
            let r = (e.map { length($0.0 - c) + $0.1 }.max() ?? 0) + 3
            gb.append(GroupBound(s: v4(c, r), lo: Int32(pr.count), hi: Int32(pr.count + list.count))); pr += list
        }
        pr += props.prims
        var u = UniformsT()
        let sx = box.w / Float(w), far: Float = 800
        let o = cam.right * box.x0 - cam.up * box.y0 - cam.dir * 400
        u.org = v4(o); u.dx = v4(cam.right * sx); u.dy = v4(-cam.up * (box.h / Float(h))); u.dir = v4(cam.dir)
        u.w = Int32(w); u.h = Int32(h); u.np = Int32(pr.count); u.nPaint = Int32(b.paints.count); u.nCloth = Int32(b.cloths.count); u.body = body ? 1 : 0; u.far = far
        if b.soles.count == 2 { u.sole0 = b.soles[0]; u.sole1 = b.soles[1] }
        func buf<T>(_ a: [T]) -> MTLBuffer { dev.makeBuffer(bytes: a, length: max(16, MemoryLayout<T>.stride * a.count), options: .storageModeShared)! }
        let out = dev.makeBuffer(length: MemoryLayout<Hit>.stride * w * h, options: .storageModeShared)!
        let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!
        e.setComputePipelineState(pso); e.setBytes(&u, length: MemoryLayout<UniformsT>.stride, index: 0)
        e.setBuffer(buf(pr), offset: 0, index: 1); e.setBuffer(buf(b.joints), offset: 0, index: 2)
        e.setBuffer(buf(b.paints), offset: 0, index: 3); e.setBuffer(buf(b.cloths), offset: 0, index: 4); e.setBuffer(out, offset: 0, index: 5); e.setBuffer(buf(gb), offset: 0, index: 6)
        e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        e.endEncoding(); c.commit(); c.waitUntilCompleted()
        if let er = c.error { fatalError("\(er)") }
        return Array(UnsafeBufferPointer(start: out.contents().bindMemory(to: Hit.self, capacity: w * h), count: w * h))
    }
}
