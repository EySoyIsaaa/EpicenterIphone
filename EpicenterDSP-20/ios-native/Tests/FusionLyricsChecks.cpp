#include "../../fusion/lyrics/Lyrics.hpp"
#include <cassert>
#include <iostream>
using namespace fusion;
int main() {
    auto plain=parse("First\nSecond");assert(plain.mode=="static"&&plain.lines.size()==2&&plain.active(2000)==-1);
    auto l=parse("[offset:+100]\n[00:05.1][00:10.10]<00:05.100>One <00:05.800>two<00:06.000>\n[00:03.220]Old");
    assert(l.mode=="word"&&l.lines.size()==3&&l.lines[1].ms==5000);
    assert(l.active(3119)==-1&&l.active(3120)==0&&l.active(4999,1)==1&&l.active(5900)==-1);
    assert(l.lines[2].words[1].ms==10700&&l.lines[1].text=="One two");
    assert(l.active(10200)==2&&l.active(3210)==0&&l.active(3210)==0);
    auto xml=parse("<tt xmlns='http://www.w3.org/ns/ttml'><body><div><p begin='2s' end='4s'><span begin='0s'>Hi </span><span begin='0.5s'>there</span></p></div></body></tt>");
    assert(xml.lines.size()==1&&xml.lines[0].words[1].ms==2500&&xml.active(4000)==-1);
    assert(xml.lines[0].text=="Hi there");
    assert(parse("\xef\xbb\xbf[00:01.25]\"Test\"").json().find("\\\"Test\\\"")!=std::string::npos);
    bool invalid=false;try{parse("<tt><body></tt>");}catch(...){invalid=true;}assert(invalid);
    bool tooBig=false;try{parse(std::string(1048577,'a'));}catch(...){tooBig=true;}assert(tooBig);
    std::string repeated;
    for(int i=0;i<1200;++i) repeated+="[00:01]";
    bool expanded=false;
    try {parse(repeated+std::string(10000,'a'));} catch(const std::invalid_argument&) {expanded=true;}
    assert(expanded);
    auto tag=[](std::string id,std::string payload){
        std::string frame=id+std::string(3,'\0')+char(payload.size())+std::string(2,'\0')+payload;
        std::string file=std::string("ID3\3\0\0",6)+std::string(3,'\0')+char(frame.size())+frame;
        return std::vector<uint8_t>(file.begin(),file.end());
    };
    assert(embedded(tag("USLT",std::string("\3eng\0Hello",10)))=="Hello");
    auto sylt=tag("SYLT",std::string("\3eng\2\1\0Beat\0\0\0\3\xe8",16));
    assert(parse(embedded(sylt)).lines.front().ms==1000);
    auto le=[](int x){return std::string(1,char(x))+std::string(3,'\0');};
    std::string comment="LYRICS=Words",block=le(1)+"v"+le(1)+le(comment.size())+comment;
    std::string flac=std::string("fLaC\x84\0\0",7)+char(block.size())+block;
    assert(embedded({flac.begin(),flac.end()})=="Words");
    assert(embedded({0,1,2}).empty());
    std::cout<<"Static, timed, enhanced, TTML, time offsets, seek, pause, tags and bounds passed.\n";
}
