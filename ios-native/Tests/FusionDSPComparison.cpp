#include "EpicenterDSPCore.hpp"
#include "EpicenterHeadphonesCore.hpp"
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
// Write the complete Float32 output, including block boundaries, for exact comparison.
int main(int argc,char** argv){
    if(argc!=2)return 2;
    auto out=std::fopen(argv[1],"wb");if(!out)return 3;
    for(int rate:{44100,48000,96000,192000}){
        for(bool headphones:{false,true}){
            epicenter::EpicenterDSPCore car;car.prepare(rate,2,257);car.setEnabled(true);car.setParameters(85,42,49,89,95);
            epicenter::HeadphonesBassCore hp;hp.prepare(rate,2);hp.setIntensity(85);
            std::array<float,257> l{},r{};float* channels[]={l.data(),r.data()};
            for(int packet=0;packet<300;packet++){
                for(int j=0;j<257;j++){double t=(packet*257+j)/double(rate);
                    l[j]=float(.24*std::sin(2*3.141592653589793*(70+t*30)*t)+.05*std::sin(1100*t));r[j]=l[j]*.75f;}
                if(headphones)hp.process(channels,2,l.size());else car.process(channels,2,l.size());
                for(auto ch:channels){for(int j=0;j<257;j++)if(!std::isfinite(ch[j]))return 4;
                    if(std::fwrite(ch,sizeof(float),257,out)!=257)return 5;}
            }
        }
    }
    return std::fclose(out);
}
