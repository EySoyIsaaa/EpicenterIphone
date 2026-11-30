#include "Lyrics.hpp"
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string_view>
namespace fusion {
namespace {
using View=std::string_view;
unsigned number(View v,bool sync=false,bool little=false){
    unsigned out=0;for(size_t i=0;i<v.size();++i)out=(out<<(sync?7:8))|static_cast<unsigned char>(v[little?v.size()-i-1:i]);return out;
}
void utf8(std::string& out,unsigned c){
    if(c<=127)out+=char(c);
    else if(c<2048){out+=char(192|(c>>6));out+=char(128|(c&63));}
    else if(c<65536){out+=char(224|(c>>12));out+=char(128|((c>>6)&63));out+=char(128|(c&63));}
    else{out+=char(240|(c>>18));out+=char(128|((c>>12)&63));out+=char(128|((c>>6)&63));out+=char(128|(c&63));}
}
std::string decode(View s,int enc,bool& little){
    if(enc==3)return std::string(s);
    std::string out;
    if(enc==0){for(unsigned char c:s)utf8(out,c);return out;}
    if(s.substr(0,2)=="\xff\xfe"){little=true;s.remove_prefix(2);}
    else if(s.substr(0,2)=="\xfe\xff"){little=false;s.remove_prefix(2);}
    while(s.size()>=2){auto c=number(s.substr(0,2),false,little);s.remove_prefix(2);
        if(c>=0xd800&&c<=0xdbff&&s.size()>=2){auto low=number(s.substr(0,2),false,little);if(low>=0xdc00&&low<=0xdfff){c=65536+(c-0xd800)*1024+low-0xdc00;s.remove_prefix(2);}}
        utf8(out,c>=0xd800&&c<=0xdfff?0xfffd:c);
    }return out;
}
View field(View& s,int enc){
    size_t step=enc==1||enc==2?2:1;
    for(size_t i=0;i+step<=s.size();i+=step)if(!number(s.substr(i,step))){
        auto v=s.substr(0,i);s.remove_prefix(i+step);return v;
    }
    auto v=s;s={};return v;
}
std::string id3(View v){
    if(v.size()<10||v[3]<3||v[3]>4||(v[5]&0xc0))return {};
    int version=v[3];v=v.substr(10,number(v.substr(6,4),true));std::string plain;
    while(v.size()>=10){
        auto id=v.substr(0,4);auto n=number(v.substr(4,4),version==4);auto flags=v[9];v.remove_prefix(10);
        if(!n||n>v.size())break;
        auto s=v.substr(0,n);v.remove_prefix(n);
        if(flags||s.size()<5||(id!="USLT"&&id!="SYLT"))continue;
        int enc=s[0];if(enc<0||enc>3)continue;bool little=false;
        if(id=="USLT"){s.remove_prefix(4);decode(field(s,enc),enc,little);plain=decode(field(s,enc),enc,little);continue;}
        if(s.size()<7||s[4]!=2||(s[5]!=1 && s[5]!=0))continue;
        s.remove_prefix(6);decode(field(s,enc),enc,little);std::string lrc;
        while(!s.empty()){
            auto word=decode(field(s,enc),enc,little);if(s.size()<4)break;
            auto t=number(s.substr(0,4));s.remove_prefix(4);char stamp[32];
            std::snprintf(stamp,sizeof(stamp),"[%02u:%02u.%03u]",t/60000,(t/1000)%60,t%1000);
            bool newLine=lrc.empty() || word.find_first_of("\r\n")==0;
            if(newLine){
                if(!lrc.empty())lrc+="\n";
                lrc+=stamp;
                auto first=word.find_first_not_of("\r\n");
                word=first==std::string::npos?"":word.substr(first);
            }
            std::string mark=stamp;mark.front()='<';mark.back()='>';
            lrc+=mark+word;
        }if(!lrc.empty())return lrc;
    }return plain;
}
std::string vorbis(View s){
    auto take=[&](View& v){if(s.size()<4)return false;auto len=number(s.substr(0,4),false,true);s.remove_prefix(4);if(len>s.size())return false;v=s.substr(0,len);s.remove_prefix(len);return true;};
    View v;if(!take(v)||s.size()<4)return {};auto count=number(s.substr(0,4),false,true);s.remove_prefix(4);
    std::string plain;
    for(unsigned i=0;i<count&&take(v);i++){
        auto sep=v.find('=');if(sep==v.npos||sep>40)continue;std::string key(v.substr(0,sep));for(auto& c:key)if(c>='a'&&c<='z')c-=32;
        if(key=="SYNCEDLYRICS"||key=="SYNCHRONIZEDLYRICS")return std::string(v.substr(sep+1));
        if(key=="LYRICS"||key=="UNSYNCEDLYRICS")plain=v.substr(sep+1);
    }return plain;
}
}
std::string embedded(const std::vector<uint8_t>& header){
    if(header.empty())return {};
    View s(reinterpret_cast<const char*>(header.data()),header.size());
    if(s.substr(0,3)=="ID3")return id3(s);
    if(s.substr(0,4)=="fLaC"){s.remove_prefix(4);while(s.size()>=4){int type=s[0]&127;bool last=s[0]&128;auto n=number(s.substr(1,3));s.remove_prefix(4);if(n>s.size())break;if(type==4)return vorbis(s.substr(0,n));if(last)break;s.remove_prefix(n);}}
    std::string packet;
    while(s.size()>=27 && s.substr(0,4)=="OggS"){
        unsigned n=static_cast<unsigned char>(s[26]);if(s.size()<27+n)break;
        auto laces=s.substr(27,n);s.remove_prefix(27+n);
        for(unsigned char len:laces){if(len>s.size())return {};packet.append(s.substr(0,len));s.remove_prefix(len);
            if(len<255){View p(packet);if(p.substr(0,7)=="\x03vorbis")return vorbis(p.substr(7));if(p.substr(0,8)=="OpusTags")return vorbis(p.substr(8));packet.clear();}}
    }return {};
}
}
