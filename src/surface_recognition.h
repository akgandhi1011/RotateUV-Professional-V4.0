#pragma once
// Stage 2: resolution/pose-independent surface recognition diagnostics.
// Not a seam planner. Keeps the RUVSEAM 1 file and legacy routing unchanged.
// This header intentionally depends only on the Vec3, ObjMesh and MeshTopo
// declarations in autoseam_worker.cpp, preserving the existing build system.

struct RUVSurfaceRegion {
    Vec3 normal{};
    Vec3 center{};
    double area=0;
    int faces=0;
    double maxDeviationDegrees=0;
    int firstVertex=-1;
};

struct RUVSurfaceReport {
    bool roundedBox=false;
    bool chamferBox=false;
    std::array<Vec3,3> axes{}; // local primary normals; meaningful only for recognized six-plane boxes
    int primaryPlanes=0;
    int filletBands=0;
    int filletRegionComponents=0;
    int cornerPatches=0;
    int cornerRegionComponents=0;
    int transitionFaces=0;
    double primaryAreaFraction=0;
    double maxCoreNormalSpreadDegrees=0;
};

// Connectivity is used to find planar primary surfaces; unlike planarPatches(),
// each candidate face is tested against the FIXED seed plane and normal, not
// the previous face in the flood-fill. This prevents curvature drift through
// arbitrarily many tiny dihedral steps along a fillet.
static RUVSurfaceReport ruvRecognizeSurfaces(const ObjMesh &m, const MeshTopo &t,
                                            const std::vector<int> &component) {
    RUVSurfaceReport out;
    if (component.size()<12) return out;
    std::vector<unsigned char> member(m.faces.size(),0),visited(m.faces.size(),0);
    for(int f:component) member[f]=1;
    std::vector<std::vector<int>> neighbors(m.faces.size());
    for(const auto &kv:t.edges) {
        const auto &e=kv.second;
        if(e.faces.size()!=2) continue;
        int f0=e.faces[0],f1=e.faces[1];
        if(!member[f0]||!member[f1]) continue;
        neighbors[f0].push_back(f1); neighbors[f1].push_back(f0);
    }
    double totalArea=0;
    Vec3 low{1e100,1e100,1e100}, high{-1e100,-1e100,-1e100};
    std::unordered_set<int> usedVerts;
    for(int f:component) {
        totalArea+=t.faceArea[f];
        for(const auto&c:m.faces[f].c) usedVerts.insert(c.v);
    }
    for(int vi:usedVerts) {
        const Vec3 &v=m.vertices[vi-1];
        low.x=std::min(low.x,v.x);low.y=std::min(low.y,v.y);low.z=std::min(low.z,v.z);
        high.x=std::max(high.x,v.x);high.y=std::max(high.y,v.y);high.z=std::max(high.z,v.z);
    }
    const double scale=len(high-low);
    if(!(totalArea>1e-16)||!(scale>1e-12)) return out;
    const double maxPlaneGap=0.0015*scale;
    const double cosTolerance=std::cos(3.0*3.14159265358979323846/180.0);
    std::vector<int> seeds=component;
    std::sort(seeds.begin(),seeds.end(),[&](int a,int b){
        if(t.faceArea[a]!=t.faceArea[b]) return t.faceArea[a]>t.faceArea[b];
        return a<b;
    });
    std::vector<RUVSurfaceRegion> regions;
    for(int seed:seeds) {
        if(visited[seed]) continue;
        const Vec3 seedNormal=t.faceNormal[seed], seedCenter=t.faceCenter[seed];
        std::queue<int> q;
        q.push(seed);visited[seed]=1;
        Vec3 weightedNormal{},weightedCenter{};
        double area=0,maxAngle=0;
        int faces=0,firstVertex=std::numeric_limits<int>::max();
        while(!q.empty()) {
            int f=q.front();q.pop();
            for(const auto&co:m.faces[f].c)firstVertex=std::min(firstVertex,co.v);
            const double a=t.faceArea[f];
            weightedNormal=weightedNormal+t.faceNormal[f]*a;
            weightedCenter=weightedCenter+t.faceCenter[f]*a;
            area+=a;faces++;
            const double angle=std::acos(clampd(dot(t.faceNormal[f],seedNormal),-1.,1.))*180.0/3.14159265358979323846;
            maxAngle=std::max(maxAngle,angle);
            for(int n:neighbors[f]) {
                if(visited[n]) continue;
                if(dot(t.faceNormal[n],seedNormal)<cosTolerance) continue;
                if(std::abs(dot(t.faceCenter[n]-seedCenter,seedNormal))>maxPlaneGap) continue;
                visited[n]=1;q.push(n);
            }
        }
        if(area>=totalArea*0.025) {
            regions.push_back({norm(weightedNormal),weightedCenter/area,area,faces,maxAngle,firstVertex});
        }
    }
    // Equal-sized planar cores on symmetric objects must not change priority
    // because of roundoff after a rigid rotation. Resolve near-equal area
    // ties by stable OBJ vertex identity (a symmetry that geometry alone cannot
    // otherwise distinguish). Quantizing ensures a strict weak ordering.
    std::sort(regions.begin(),regions.end(),[&](const RUVSurfaceRegion&a,const RUVSurfaceRegion&b){
        const double ca=std::round((a.area/totalArea)*1.0e8);
        const double cb=std::round((b.area/totalArea)*1.0e8);
        if(ca!=cb)return ca>cb;
        return a.firstVertex<b.firstVertex;
    });
    // A high-confidence rounded-box model has six dominant planar cores,
    // organized as three near-orthogonal antiparallel normal pairs. The
    // region sizes are physical surface areas rather than triangle counts.
    if(regions.size()<6) return out;
    const size_t maxCandidates=std::min<size_t>(regions.size(),12);
    std::array<int,6> chosen{};
    bool found=false;
    // Large-plane-first matching. Do not force a box classification if six
    // valid cores cannot be found among the dominant planar patches.
    for(size_t i=0;i<maxCandidates && !found;i++)
    for(size_t j=i+1;j<maxCandidates && !found;j++) {
        if(dot(regions[i].normal,regions[j].normal)>-0.985) continue;
        for(size_t k=0;k<maxCandidates && !found;k++) {
            if(k==i||k==j) continue;
            if(std::abs(dot(regions[i].normal,regions[k].normal))>0.16) continue;
            for(size_t l=0;l<maxCandidates && !found;l++) {
                if(l==i||l==j||l==k)continue;
                if(dot(regions[k].normal,regions[l].normal)>-0.985)continue;
                for(size_t u=0;u<maxCandidates && !found;u++) {
                    if(u==i||u==j||u==k||u==l)continue;
                    if(std::abs(dot(regions[i].normal,regions[u].normal))>0.16 ||
                       std::abs(dot(regions[k].normal,regions[u].normal))>0.16)continue;
                    for(size_t v=0;v<maxCandidates && !found;v++) {
                        if(v==i||v==j||v==k||v==l||v==u)continue;
                        if(dot(regions[u].normal,regions[v].normal)>-0.985)continue;
                        chosen={{(int)i,(int)j,(int)k,(int)l,(int)u,(int)v}};
                        found=true;
                    }
                }
            }
        }
    }
    if(!found) return out;
    Vec3 ax[3]={regions[chosen[0]].normal,regions[chosen[2]].normal,regions[chosen[4]].normal};
    for(int k=0;k<3;k++) out.axes[k]=ax[k];
    out.primaryPlanes=6;
    for(int i:chosen) {
        out.primaryAreaFraction+=regions[i].area/totalArea;
        out.maxCoreNormalSpreadDegrees=std::max(out.maxCoreNormalSpreadDegrees,regions[i].maxDeviationDegrees);
    }
    // Map triangle face normals to the three intrinsic axes. Signed axis pairs
    // identify 12 coherent edge-transition types; triplets identify 8 corners.
    std::set<std::array<int,3>> bands,corners;
    std::vector<int> faceBand(m.faces.size(),-1),faceCorner(m.faces.size(),-1);
    for(int fi:component) {
        const Vec3 n=t.faceNormal[fi];
        double d[3]={dot(n,ax[0]),dot(n,ax[1]),dot(n,ax[2])};
        int rank[3]={0,1,2};
        std::sort(rank,rank+3,[&](int a,int b){return std::abs(d[a])>std::abs(d[b]);});
        if(std::abs(d[rank[0]])>=0.96) continue;
        out.transitionFaces++;
        if(std::abs(d[rank[2]])<0.18 && std::abs(d[rank[1]])>=0.18) {
            std::array<int,3> label{{0,0,0}};
            for(int k=0;k<2;k++) label[rank[k]]=d[rank[k]]>=0?1:-1;
            bands.insert(label);
            faceBand[fi]=(label[0]+1)*9+(label[1]+1)*3+label[2]+1;
        }else if(std::abs(d[rank[2]])>=0.18){
            std::array<int,3> label{{d[0]>=0?1:-1,d[1]>=0?1:-1,d[2]>=0?1:-1}};
            corners.insert(label);
            faceCorner[fi]=(label[0]+1)*9+(label[1]+1)*3+label[2]+1;
        }
    }
    out.filletBands=(int)bands.size();
    out.cornerPatches=(int)corners.size();
    // A label alone is not enough: require one connected face region for each
    // semantic band/corner to avoid hiding fragmented transition patches.
    auto countRegions=[&](const std::vector<int>&tag){
        std::vector<unsigned char> seen(m.faces.size(),0);
        int components=0;
        for(int f:component) {
            if(tag[f]<0||seen[f])continue;
            components++;std::queue<int>q;q.push(f);seen[f]=1;
            while(!q.empty()){
                int cur=q.front();q.pop();
                for(int nb:neighbors[cur])if(!seen[nb]&&tag[nb]==tag[cur]){
                    seen[nb]=1;q.push(nb);
                }
            }
        }
        return components;
    };
    out.filletRegionComponents=countRegions(faceBand);
    out.cornerRegionComponents=countRegions(faceCorner);
    // A sparse mesh can have incomplete corner samples. Do not classify it
    // as high-confidence based only on topological genus or low sharpness.
    // Stage 3.1: Do not require exactly eight face-connected *corner-normal*
    // masks.  At certain tessellation counts (notably quarter-fillet N=4),
    // curved corner faces alternate between corner and band normal classes.
    // The same physical corner is split into several pieces by that strict
    // mask even though the actual mesh patch is continuous.  Require all
    // eight geometrically signed corner sectors and the twelve continuous
    // fillet bands; then the downstream planner verifies six disk charts
    // transactionally before accepting any proposed cut network.
    // This removes a tessellation-sensitive binary topology condition rather
    // than tuning the normal classification thresholds.
    out.roundedBox=(out.primaryPlanes==6 && out.filletBands==12 &&
                    out.cornerPatches==8 && out.filletRegionComponents>=12 &&
                    out.cornerRegionComponents>=8 && out.primaryAreaFraction>0.27);
    out.chamferBox=(!out.roundedBox && out.primaryPlanes==6 &&
                    out.filletBands==12 && out.filletRegionComponents>=12 &&
                    out.cornerPatches==0 && out.transitionFaces>0 &&
                    out.primaryAreaFraction>0.27);
    return out;
}

static void ruvPrintSurfaceReport(const RUVSurfaceReport &r,size_t id){
    std::cerr<<"SURFACE_COMPONENT "<<id
             <<" CLASS "<<(r.roundedBox?"ROUNDED_BOX":(r.chamferBox?"CHAMFERED_BOX":"UNCLASSIFIED"))
             <<" PRIMARY_PLANES "<<r.primaryPlanes
             <<" FILLET_BANDS "<<r.filletBands
             <<" FILLET_REGION_COMPONENTS "<<r.filletRegionComponents
             <<" CORNER_PATCHES "<<r.cornerPatches
             <<" CORNER_REGION_COMPONENTS "<<r.cornerRegionComponents
             <<" PRIMARY_AREA_FRACTION "<<std::fixed<<std::setprecision(6)<<r.primaryAreaFraction
             <<" MAX_CORE_NORMAL_SPREAD_DEG "<<r.maxCoreNormalSpreadDegrees
             <<" TRANSITION_FACES "<<r.transitionFaces<<"\n";
}
