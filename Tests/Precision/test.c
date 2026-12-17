#include "../../Sources/Audio/Audio.h"
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
int main(int argc,char **argv) {
    assert(argc==4);
    int bits=atoi(argv[3]);
    assert(!tyReadOpenInteger(argv[1],48000,0,bits));
    assert(!tyReadOpenInteger(argv[1],44100,0,bits==16?24:16));
    for (int start=0;start<=732;start+=732) {
        TYPCM *reader=tyReadOpenInteger(argv[1],44100,start/44100.,bits);
        if (!reader) {fprintf(stderr,"Rejected %s\n",argv[1]);return 1;}
        FILE *raw=fopen(argv[2],"rb");
        assert(raw);
        fseek(raw,8*start,SEEK_SET);
        int n;
        int32_t block[1024], ref;
        while ((n=tyReadInteger(reader,block,512))>0)
            for (int i=0;i<n*2;i++) {
                assert(fread(&ref,sizeof(ref),1,raw)==1);
                if (block[i]!=ref) {fprintf(stderr,"%s: %ld expected %x got %x\n",argv[1],ftell(raw),ref,block[i]);return 2;}
            }
        assert(n==0 && fgetc(raw)==EOF);
        tyReadClose(reader);
        fclose(raw);
    }
    printf("Exact samples + seek: %s\n",argv[1]);
}
